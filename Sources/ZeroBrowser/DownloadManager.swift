import AppKit
import BrowserCore
import CoreServices
import WebKit

/// One download, for the downloads list (memory only: no download history
/// is written to disk).
final class DownloadItem {
    enum State: Equatable { case waiting, downloading, done, failed(String), cancelled }
    /// Consent key: the frame or page that started the download.
    let site: String
    fileprivate(set) var sourceURL: URL?
    fileprivate(set) var name = ""
    fileprivate(set) var state = State.waiting
    fileprivate(set) var fraction = 0.0
    fileprivate(set) var bytes: Int64 = 0
    /// While downloading: a private temporary folder (not ~/Downloads), so an
    /// unquarantined partial file is never where the user could open it.
    fileprivate(set) var partURL: URL?
    fileprivate(set) var fileURL: URL?
    fileprivate weak var download: WKDownload?
    fileprivate weak var webView: WKWebView?
    fileprivate var observation: NSKeyValueObservation?
    fileprivate var pendingHandler: ((URL?) -> Void)?

    /// The window's exceptions: its consent answers and HTTPS-only rules.
    /// Weak: a closed private window's answers go with it; a download still
    /// waiting for a decision then is refused.
    private(set) weak var exceptions: SiteExceptionStore?

    var isRunning: Bool { state == .downloading || state == .waiting }
    /// Its private window closed: it leaves the list when it ends.
    fileprivate(set) var windowClosed = false

    init(site: String, source: URL?, webView: WKWebView?, exceptions: SiteExceptionStore) {
        self.site = site; sourceURL = source; self.webView = webView; self.exceptions = exceptions
    }
}

/// Downloads: every file goes to ~/Downloads under a sanitized, unique name,
/// is quarantined (Gatekeeper checks it on first open) and is never opened
/// automatically. The first download a site starts asks for consent.
final class DownloadManager: NSObject, WKDownloadDelegate {
    static let shared = DownloadManager()
    static let didChange = Notification.Name("ZeroDownloadsDidChange")
    /// At most this many consent questions per tab, and queued downloads
    /// overall, so a page can't nag or pile up work.
    static let maxPromptsPerTab = 3
    static let maxWaitingPerTab = 10
    static let maxWaiting = 50

    /// `--downloads-dir` in tests.
    var folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
    /// The list (finished ones are trimmed; running ones never are).
    private(set) var items: [DownloadItem] = []
    /// Every running or waiting download, never trimmed: a finishing
    /// download always finds its item (quarantine, rename, cleanup).
    private var active: [ObjectIdentifier: DownloadItem] = [:]
    private var asking: String?
    /// Identifies the question on screen, so a late completion from an
    /// older sheet can't clear a newer one.
    private var askingToken = 0
    private weak var askingWindow: NSWindow?
    /// Questions a tab has used that weren't answered Allow. Weak keys: a
    /// closed tab's count goes with it and is never inherited.
    private let promptsPerTab = NSMapTable<WKWebView, NSNumber>.weakToStrongObjects()
    private var lastNotify = Date.distantPast
    private var notifyScheduled = false

    /// The site in a question that is currently on screen (test aid).
    var hasPendingQuestion: Bool { asking != nil }

    override init() {
        super.init()
        // A question waiting behind another sheet (HTTPS-only, Clear History…)
        // gets its turn when that sheet closes.
        NotificationCenter.default.addObserver(forName: NSWindow.didEndSheetNotification, object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.async { self?.askNext() }
        }
        // A window closing under its question never answers it: free the slot.
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { [weak self] note in
            guard let self, self.asking != nil, note.object as? NSWindow === self.askingWindow else { return }
            self.asking = nil
            self.askingToken += 1
            DispatchQueue.main.async { self.askNext() }
        }
    }

    private func used(_ webView: WKWebView) -> Int { promptsPerTab.object(forKey: webView)?.intValue ?? 0 }
    private func setUsed(_ webView: WKWebView, _ n: Int) { promptsPerTab.setObject(NSNumber(value: max(0, n)), forKey: webView) }

    func track(_ download: WKDownload, site: String, webView: WKWebView?, exceptions: SiteExceptionStore) {
        download.delegate = self
        let item = DownloadItem(site: DownloadConsent.normalize(site), source: download.originalRequest?.url, webView: webView, exceptions: exceptions)
        item.download = download
        active[ObjectIdentifier(download)] = item
    }

    private func item(for download: WKDownload) -> DownloadItem? { active[ObjectIdentifier(download)] }

    private func show(_ item: DownloadItem) {
        guard !items.contains(where: { $0 === item }) else { return }
        items.insert(item, at: 0)
        // Only finished entries are dropped, and only from the same window's
        // list: a private window's downloads can't push normal ones out.
        let store = item.exceptions
        let sameList = { (i: DownloadItem) in i.exceptions === store }
        while items.filter(sameList).count > 100, let i = items.lastIndex(where: { sameList($0) && !$0.isRunning }) { items.remove(at: i) }
        notify()
    }

    // MARK: WKDownloadDelegate

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String,
                  completionHandler: @escaping (URL?) -> Void) {
        guard let item = item(for: download) else { completionHandler(nil); return }
        if let u = response.url { item.sourceURL = u } // the final URL, after redirects
        item.name = DownloadNaming.sanitize(suggestedFilename, url: item.sourceURL)
        guard let store = item.exceptions else { drop(item); completionHandler(nil); return }
        let decision = store.downloads.decide(site: item.site)
        // HTTPS-only covers downloads too: no installer over cleartext. Only
        // listed for a site you allowed (others can't fill the list).
        if let u = item.sourceURL, !Self.secureEnough(u, store.https) {
            if decision == .allow { fail(item, "Not downloaded: the connection isn\u{2019}t secure (HTTP)") } else { drop(item) }
            completionHandler(nil)
            return
        }
        switch decision {
        case .allow:
            completionHandler(destination(for: item))
        case .deny:
            drop(item)
            completionHandler(nil)
        case .ask:
            // Each tab gets a few questions (counting the ones already
            // waiting) and a share of the queue, so one page can't nag or
            // crowd out other tabs.
            let queued = active.values.filter { $0.pendingHandler != nil }
            let tabQueued = queued.filter { $0.webView === item.webView }
            let alreadyQueued = tabQueued.contains { $0.site == item.site }
            let waitingQuestions = Set(tabQueued.map(\.site)).count
            let budgetLeft = item.webView.map { Self.maxPromptsPerTab - used($0) - waitingQuestions } ?? 0
            if queued.count >= Self.maxWaiting || tabQueued.count >= Self.maxWaitingPerTab
                || (!alreadyQueued && budgetLeft <= 0) {
                drop(item)
                completionHandler(nil)
                return
            }
            item.pendingHandler = completionHandler
            show(item)
            // From a full-screen page (its web view is in WebKit's window, not
            // a browser window): full screen ends first, then the question.
            if let wv = item.webView, let (_, tab) = BrowserWindowController.owner(ofFullscreenWindow: wv.window),
               tab.liveWebView === wv {
                tab.leaveFullscreen(before: .download) { [weak self] in self?.askNext() }
                return
            }
            askNext()
        }
    }

    /// Plain-http files are refused unless HTTPS-only would load that host
    /// over http anyway (local hosts, an exception the user granted).
    /// `policy`: the HTTPS-only rules of the window the download came from.
    static func secureEnough(_ url: URL, _ policy: HTTPSOnlyPolicy) -> Bool {
        guard url.scheme?.lowercased() == "http" else { return true }
        if case .allow = policy.decide(url, upgrading: []) { return true }
        return false
    }

    /// Shows the next consent question, only over the tab that asked while it
    /// is the current tab of its window and no other sheet is up (a
    /// background tab can't put its question over the page you're looking
    /// at). Called again on tab switches and after each answer.
    func askNext() {
        guard asking == nil else { return }
        // Downloads whose tab (or private window) is gone are dropped.
        for item in active.values where item.pendingHandler != nil && (item.webView == nil || item.exceptions == nil) {
            let h = item.pendingHandler; item.pendingHandler = nil
            drop(item); h?(nil)
        }
        // The first queued question whose tab is in front of a window with no
        // other sheet up (retried when sheets close and tabs switch).
        guard let item = active.values.first(where: {
                  $0.pendingHandler != nil && Self.isFrontTab($0.webView) && $0.webView?.window?.attachedSheet == nil }),
              let webView = item.webView, let window = webView.window else { return }
        let site = item.site
        guard let store = item.exceptions else { return }
        asking = site
        askingToken += 1
        let token = askingToken
        askingWindow = window
        setUsed(webView, used(webView) + 1)
        let alert = NSAlert()
        alert.messageText = site.isEmpty ? "Allow downloads from this page?" : "Allow downloads on \u{201C}\(site)\u{201D}?"
        alert.informativeText = "The site wants to save \u{201C}\(item.name)\u{201D} to your Downloads folder. Files are never opened automatically, and macOS checks apps and installers before they first open. \(store.isPrivate ? "Your answer lasts until you close this private window." : "Your answer lasts until you quit.")"
        // "Don't Allow" is the default: a Return the page times to land
        // while you type can't grant it. Allow is briefly disabled too.
        let deny = alert.addButton(withTitle: "Don\u{2019}t Allow")
        deny.keyEquivalent = "\r" // AppKit gives "Don't…" titles no Return key by default
        let allow = alert.addButton(withTitle: "Allow")
        allow.keyEquivalent = ""
        allow.isEnabled = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { allow.isEnabled = true }
        alert.beginSheetModal(for: window) { [weak self, weak webView] response in
            guard let self, self.askingToken == token else { return } // superseded (window closed)
            switch response {
            case .alertSecondButtonReturn:
                // Allow doesn't use up the tab's budget: you wanted the file.
                if let webView { self.setUsed(webView, self.used(webView) - 1) }
                self.answer(site: site, store: store, webView: webView, allow: true)
            case .alertFirstButtonReturn: self.answer(site: site, store: store, webView: webView, allow: false)
            default:
                // Closed without an answer (sheet aborted): nothing is
                // decided and no budget used; the downloads wait.
                if let webView { self.setUsed(webView, self.used(webView) - 1) }
                self.asking = nil
                DispatchQueue.main.async { self.askNext() }
            }
        }
        // NSAlert assigns key equivalents while laying out: set ours after.
        deny.keyEquivalent = "\r"
        allow.keyEquivalent = ""
    }

    static func isFrontTab(_ webView: WKWebView?) -> Bool {
        guard let webView, let wc = webView.window?.windowController as? BrowserWindowController else { return false }
        return wc.current?.liveWebView === webView
    }

    /// The answer is kept in the asking window's exceptions (a private
    /// window's stay in it) and covers only downloads waiting there.
    private func answer(site: String, store: SiteExceptionStore, webView: WKWebView?, allow: Bool) {
        asking = nil
        if allow { store.downloads.allow(site) } else { store.downloads.deny(site) }
        // Hostless pages aren't remembered: the answer covers what was queued with this question.
        for item in active.values where item.pendingHandler != nil && item.exceptions === store && item.site == site
            && (!site.isEmpty || item.webView === webView) {
            let handler = item.pendingHandler!
            item.pendingHandler = nil
            if allow, item.state == .waiting {
                handler(destination(for: item))
            } else {
                drop(item)
                handler(nil)
            }
        }
        askNext()
    }

    /// Our own per-user temporary folder (0700) for partial files. Emptied at
    /// launch and on quit, so a crash never leaves partial files around for long.
    static let partialFolder = FileManager.default.temporaryDirectory.appendingPathComponent("ZeroBrowser-downloads", isDirectory: true)

    /// At launch: removes partial files a crash may have left.
    static func cleanPartialFolder() {
        try? FileManager.default.removeItem(at: partialFolder)
    }

    private func makePartialFolder() -> URL? {
        let dir = Self.partialFolder
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
            return dir
        } catch { return nil } // retried on the next download
    }

    private func destination(for item: DownloadItem) -> URL? {
        guard let dir = makePartialFolder() else { fail(item, "No temporary folder"); return nil }
        let part = dir.appendingPathComponent(UUID().uuidString + ".zsdownload")
        item.partURL = part
        item.state = .downloading
        show(item)
        if let download = item.download {
            item.observation = download.progress.observe(\.completedUnitCount) { [weak self, weak item] p, _ in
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
        guard let item = active.removeValue(forKey: ObjectIdentifier(download)) else { return }
        guard let part = item.partURL else { return }
        guard item.state == .downloading else { try? FileManager.default.removeItem(at: part); return } // cancelled meanwhile
        let fm = FileManager.default
        do {
            try Self.quarantine(part)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            let final = DownloadNaming.unique(item.name) { fm.fileExists(atPath: self.folder.appendingPathComponent($0).path) }
            var dest = folder.appendingPathComponent(final)
            try fm.moveItem(at: part, to: dest)
            var v = URLResourceValues()
            v.hasHiddenExtension = false // Finder shows the real extension
            try? dest.setResourceValues(v)
            item.name = final
            item.fileURL = dest
            item.fraction = 1
            item.bytes = ((try? fm.attributesOfItem(atPath: dest.path))?[.size] as? Int64) ?? item.bytes
            finish(item, .done)
        } catch {
            // Never leave an unquarantined file behind.
            try? fm.removeItem(at: part)
            finish(item, .failed(error.localizedDescription))
        }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        guard let item = active.removeValue(forKey: ObjectIdentifier(download)) else { return }
        if let part = item.partURL { try? FileManager.default.removeItem(at: part) }
        if item.state == .downloading || item.state == .waiting { finish(item, .failed(error.localizedDescription)) }
    }

    /// Redirects: http(s) only, and HTTPS-only applies (no https → http hop).
    func download(_ download: WKDownload, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                  decisionHandler: @escaping (WKDownload.RedirectPolicy) -> Void) {
        // Judged by the rules of the window it came from; an unknown download is refused.
        guard let url = request.url, let policy = item(for: download)?.exceptions?.https,
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""), Self.secureEnough(url, policy) else {
            decisionHandler(.cancel); return
        }
        decisionHandler(.allow)
    }

    // MARK: Actions

    func cancel(_ item: DownloadItem) {
        guard item.state == .downloading || item.state == .waiting else { return }
        if let handler = item.pendingHandler { item.pendingHandler = nil; handler(nil) }
        finish(item, .cancelled)
        guard let d = item.download else {
            if let part = item.partURL { try? FileManager.default.removeItem(at: part) }
            return
        }
        // Stays in `active` (marked cancelled) until WebKit has stopped
        // writing; then the partial file goes. A late didFinish/didFail for
        // it also only cleans up.
        let key = ObjectIdentifier(d)
        d.cancel { [weak self] _ in
            DispatchQueue.main.async {
                if let part = item.partURL { try? FileManager.default.removeItem(at: part) }
                self?.active[key] = nil
            }
        }
    }

    /// App quit: running downloads stop and the partial-file folder goes.
    func cancelAll() {
        for item in Array(active.values) { cancel(item) }
        Self.cleanPartialFolder()
    }

    /// A tab moved to a new page: its question budget starts over.
    func pageChanged(in webView: WKWebView) { promptsPerTab.removeObject(forKey: webView) }

    func showInFinder(_ item: DownloadItem) {
        guard let url = item.fileURL, FileManager.default.fileExists(atPath: url.path) else { NSSound.beep(); return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// The list a window shows: the downloads its own pages started. A
    /// private window's never show in normal windows or in other private
    /// windows (normal windows share one store, so they share one list).
    func items(for store: SiteExceptionStore) -> [DownloadItem] {
        items.filter { $0.exceptions === store }
    }

    /// Clear in a window's list: only that window's finished downloads.
    func clearFinished(for store: SiteExceptionStore) {
        items.removeAll { $0.exceptions === store && !$0.isRunning }
        notify()
    }

    /// A private window closed: its finished downloads leave the list (the
    /// files you saved stay in Downloads). Running ones keep going — you
    /// allowed them — and leave the list when they end (see `finish`).
    func privateWindowClosed(_ store: SiteExceptionStore) {
        guard store.isPrivate else { return }
        // Still waiting for an answer: nobody can give it now.
        for item in active.values where item.exceptions === store && item.pendingHandler != nil {
            let h = item.pendingHandler; item.pendingHandler = nil
            drop(item); h?(nil)
        }
        // Marked rather than relying on the weak store going nil: the window
        // (and its store) is released a moment after this, and a download
        // ending in between must still leave.
        for item in items where item.exceptions === store { item.windowClosed = true }
        items.removeAll { $0.windowClosed && !$0.isRunning }
        notify()
        askNext()
    }

    /// Test aids (--private-test): a download listed for `store`, finished
    /// or still running, and the end of a running one.
    func addForTest(name: String, store: SiteExceptionStore, running: Bool = false) {
        let item = DownloadItem(site: "test.example", source: nil, webView: nil, exceptions: store)
        item.name = name
        item.state = running ? .downloading : .done
        show(item)
    }

    func finishForTest(name: String) {
        if let item = items.first(where: { $0.name == name && $0.isRunning }) { finish(item, .done) }
    }

    /// A refused or over-limit download: not listed at all (a page can't
    /// fill the list), just forgotten.
    private func drop(_ item: DownloadItem) {
        if let d = item.download { active[ObjectIdentifier(d)] = nil }
        item.state = .cancelled
        items.removeAll { $0 === item }
        notify()
    }

    private func fail(_ item: DownloadItem, _ why: String) {
        if let d = item.download { active[ObjectIdentifier(d)] = nil }
        show(item)
        finish(item, .failed(why))
    }

    private func finish(_ item: DownloadItem, _ state: DownloadItem.State) {
        item.state = state
        item.observation = nil
        // Its private window is gone: no list shows it any more.
        if item.windowClosed || item.exceptions == nil { items.removeAll { $0 === item } }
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
}
