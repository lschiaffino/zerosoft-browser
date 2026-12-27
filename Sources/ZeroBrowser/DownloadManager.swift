import AppKit
import BrowserCore
import CoreServices
import WebKit

/// One download, for the downloads list (memory only: no download history
/// is written to disk).
final class DownloadItem {
    enum State: Equatable { case waiting, downloading, done, failed(String), cancelled }
    fileprivate(set) var sourceURL: URL?
    let pageURL: URL?
    fileprivate(set) var name = ""
    fileprivate(set) var state = State.waiting
    fileprivate(set) var fraction = 0.0
    fileprivate(set) var bytes: Int64 = 0
    /// Where WebKit writes while downloading ("name.zsdownload"), then the
    /// final file once it is quarantined and renamed.
    fileprivate(set) var partURL: URL?
    fileprivate(set) var fileURL: URL?
    fileprivate weak var download: WKDownload?
    fileprivate var observation: NSKeyValueObservation?

    init(source: URL?, page: URL?) { sourceURL = source; pageURL = page }
}

/// Downloads: every file goes to ~/Downloads under a sanitized, unique name,
/// is quarantined (Gatekeeper checks it on first open) and is never opened
/// automatically. The first download a site starts asks for consent.
final class DownloadManager: NSObject, WKDownloadDelegate {
    static let shared = DownloadManager()
    static let didChange = Notification.Name("ZeroDownloadsDidChange")
    static let partExtension = "zsdownload"

    /// `--downloads-dir` in tests.
    var folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
    private(set) var items: [DownloadItem] = []
    private var consent = DownloadConsent()
    /// Destination callbacks waiting for the user's answer, per site (one sheet per site).
    private var waiting: [String: [(WKDownload, URLResponse, String, (URL?) -> Void)]] = [:]
    private var lastNotify = Date.distantPast
    private var notifyScheduled = false

    func track(_ download: WKDownload, page: URL?) {
        download.delegate = self
        let item = DownloadItem(source: download.originalRequest?.url, page: page)
        item.download = download
        items.insert(item, at: 0)
        if items.count > 100 { items.removeLast(items.count - 100) }
        notify()
    }

    private func item(for download: WKDownload) -> DownloadItem? { items.first { $0.download === download } }

    // MARK: WKDownloadDelegate

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String,
                  completionHandler: @escaping (URL?) -> Void) {
        guard let item = item(for: download) else { completionHandler(nil); return }
        if let u = response.url { item.sourceURL = u } // the final URL, after redirects
        let site = DownloadConsent.site(page: item.pageURL, file: item.sourceURL)
        switch consent.decide(site: site) {
        case .allow:
            completionHandler(destination(for: item, response: response, suggested: suggestedFilename))
        case .deny:
            finish(item, .cancelled)
            completionHandler(nil)
        case .ask:
            let first = waiting[site] == nil
            waiting[site, default: []].append((download, response, suggestedFilename, completionHandler))
            if first { ask(site: site, window: download.webView?.window, file: DownloadNaming.sanitize(suggestedFilename, url: response.url)) }
        }
    }

    /// Native sheet (a page can't draw or click it): "Allow downloads on site?".
    private func ask(site: String, window: NSWindow?, file: String) {
        let alert = NSAlert()
        alert.messageText = site.isEmpty ? "Allow downloads from this page?" : "Allow downloads on \u{201C}\(site)\u{201D}?"
        alert.informativeText = "The site wants to save \u{201C}\(file)\u{201D} to your Downloads folder. Files are never opened automatically, and macOS checks apps and installers before they first open. Your answer lasts until you quit."
        alert.addButton(withTitle: "Allow")
        alert.addButton(withTitle: "Don\u{2019}t Allow")
        let answer: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            self?.answer(site: site, allow: response == .alertFirstButtonReturn)
        }
        if let window, window.attachedSheet == nil {
            alert.beginSheetModal(for: window, completionHandler: answer)
        } else {
            answer(alert.runModal())
        }
    }

    private func answer(site: String, allow: Bool) {
        if allow { consent.allow(site) } else { consent.deny(site) }
        for (download, response, suggested, handler) in waiting.removeValue(forKey: site) ?? [] {
            guard let item = item(for: download) else { handler(nil); continue }
            if allow {
                handler(destination(for: item, response: response, suggested: suggested))
            } else {
                finish(item, .cancelled)
                handler(nil)
            }
        }
    }

    /// A unique, sanitized name; WebKit writes to "name.zsdownload" until done.
    private func destination(for item: DownloadItem, response: URLResponse, suggested: String) -> URL? {
        let fm = FileManager.default
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = DownloadNaming.unique(DownloadNaming.sanitize(suggested, url: response.url ?? item.sourceURL)) { [folder, items] n in
            fm.fileExists(atPath: folder.appendingPathComponent(n).path)
                || fm.fileExists(atPath: folder.appendingPathComponent(n + "." + Self.partExtension).path)
                || items.contains { $0.name == n && ($0.state == .downloading || $0.state == .waiting) && $0.partURL != nil }
        }
        let part = folder.appendingPathComponent(name + "." + Self.partExtension)
        item.name = name
        item.partURL = part
        item.state = .downloading
        if let download = item.download {
            item.observation = download.progress.observe(\.fractionCompleted) { [weak self, weak item] p, _ in
                DispatchQueue.main.async {
                    item?.fraction = p.fractionCompleted
                    item?.bytes = p.completedUnitCount
                    self?.notify(throttled: true)
                }
            }
        }
        notify()
        return part
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let item = item(for: download), let part = item.partURL else { return }
        do {
            try Self.quarantine(part)
            let fm = FileManager.default
            let final = DownloadNaming.unique(item.name) { fm.fileExists(atPath: self.folder.appendingPathComponent($0).path) }
            let dest = folder.appendingPathComponent(final)
            try fm.moveItem(at: part, to: dest)
            item.name = final
            item.fileURL = dest
            item.fraction = 1
            finish(item, .done)
        } catch {
            // Never leave an unquarantined file behind.
            try? FileManager.default.removeItem(at: part)
            finish(item, .failed(error.localizedDescription))
        }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        guard let item = item(for: download) else { return }
        if let part = item.partURL { try? FileManager.default.removeItem(at: part) }
        if item.state != .cancelled { finish(item, .failed(error.localizedDescription)) }
    }

    /// Redirects during a download are allowed only to http(s).
    func download(_ download: WKDownload, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                  decisionHandler: @escaping (WKDownload.RedirectPolicy) -> Void) {
        let scheme = request.url?.scheme?.lowercased()
        decisionHandler(scheme == "https" || scheme == "http" ? .allow : .cancel)
    }

    // MARK: Actions

    func cancel(_ item: DownloadItem) {
        guard item.state == .downloading || item.state == .waiting else { return }
        finish(item, .cancelled)
        item.download?.cancel { _ in
            DispatchQueue.main.async { if let part = item.partURL { try? FileManager.default.removeItem(at: part) } }
        }
    }

    func showInFinder(_ item: DownloadItem) {
        guard let url = item.fileURL, FileManager.default.fileExists(atPath: url.path) else { NSSound.beep(); return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func clearFinished() {
        items.removeAll { $0.state != .downloading && $0.state != .waiting }
        notify()
    }

    private func finish(_ item: DownloadItem, _ state: DownloadItem.State) {
        item.state = state
        item.observation = nil
        notify()
    }

    private func notify(throttled: Bool = false) {
        if throttled {
            // Progress: at most 4 list refreshes a second.
            guard !notifyScheduled else { return }
            let wait = max(0, 0.25 - Date().timeIntervalSince(lastNotify))
            notifyScheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
                self?.notifyScheduled = false
                self?.notify()
            }
            return
        }
        lastNotify = Date()
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }

    /// Marks a file as downloaded from the web (com.apple.quarantine), so
    /// Gatekeeper checks apps, installers and scripts before they first run.
    ///
    /// No source or page URL is recorded: macOS would copy them into its
    /// QuarantineEventsV2 database, a download history that outlives Clear
    /// History. Gatekeeper doesn't need them to check the file.
    static func quarantine(_ url: URL) throws {
        let props: [String: Any] = [
            kLSQuarantineTypeKey as String: kLSQuarantineTypeWebDownload as String,
            kLSQuarantineAgentNameKey as String: "zerosoft browser",
        ]
        // WebKit may have written a bare quarantine (no agent); ours replaces
        // it. If writing ours fails the caller deletes the file.
        removexattr(url.path, "com.apple.quarantine", 0)
        var values = URLResourceValues()
        values.quarantineProperties = props
        var u = url
        try u.setResourceValues(values)
        guard getxattr(url.path, "com.apple.quarantine", nil, 0, 0, 0) > 0 else { throw CocoaError(.fileWriteUnknown) }
    }

    /// Test aid: answers a pending consent question.
    var hasPendingQuestion: Bool { !waiting.isEmpty }
}
