import AppKit
import BrowserCore
import CoreServices

/// `ZeroBrowser --downloads-dir /tmp/dl --download-test out.png http://127.0.0.1:PORT/index.html`:
/// on a local test page with `#zip` (a .zip link) and `#spoof` (an
/// `<a download>` whose suggested name has "../" and a right-to-left
/// override), checks: the first download asks for consent (native sheet),
/// files land under a sanitized, unique name, are quarantined, never replace
/// an existing file, and the page stays put. Screenshots the sheet
/// (out-sheet.png) and the downloads list (out.png). Needs --downloads-dir,
/// so a test never writes to ~/Downloads.
final class DownloadTest {
    let controller: BrowserWindowController
    let output: URL
    let page: URL
    private var failures = 0
    private var mgr: DownloadManager { .shared }

    init(controller: BrowserWindowController, output: URL, page: URL) {
        self.controller = controller
        self.output = output
        self.page = page
    }

    private func check(_ ok: Bool, _ name: String) {
        print("download-test: \(ok ? "PASS" : "FAIL") \(name)")
        if !ok { failures += 1 }
    }

    func run() {
        guard CommandLine.arguments.contains("--downloads-dir") else {
            print("download-test: needs --downloads-dir (never writes to ~/Downloads)"); exit(2)
        }
        controller.onFinishLoad = { [weak self] _ in
            self?.controller.onFinishLoad = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self?.firstDownload() }
        }
        controller.current?.load(Self.fresh(page))
    }

    /// The page with a query unique to this run. Every suite serves its own
    /// index.html on 127.0.0.1:PORT, WebKit's disk cache keys on the URL, and
    /// python's http.server answers the revalidation with 304 from the file
    /// date alone: without this, another suite's cached page (dialogs,
    /// pop-ups) loaded here and every check failed.
    static func fresh(_ page: URL) -> URL {
        guard var c = URLComponents(url: page, resolvingAgainstBaseURL: false) else { return page }
        c.queryItems = (c.queryItems ?? []) + [URLQueryItem(name: "run", value: UUID().uuidString)]
        return c.url ?? page
    }

    private func click(_ id: String) {
        controller.current?.liveWebView?.evaluateJavaScript("document.getElementById('\(id)').click()")
    }

    private func firstDownload() {
        click("zip")
        after(1.5) { [self] in
            let sheet = controller.window?.attachedSheet
            check(sheet != nil && mgr.hasPendingQuestion, "first download from the site asks first (native sheet)")
            let buttons = Self.buttons(in: sheet?.contentView)
            let allow = buttons.first { $0.title == "Allow" }, deny = buttons.first { $0.title == "Don\u{2019}t Allow" }
            check(allow?.keyEquivalent == "" && deny?.keyEquivalent == "\r", "Return means Don\u{2019}t Allow; Allow has no key (\(buttons.map { "\($0.title)=\($0.keyEquivalent.unicodeScalars.map { $0.value })" }))")
            check(!FileManager.default.fileExists(atPath: mgr.folder.appendingPathComponent("report.zip").path)
                  && !FileManager.default.fileExists(atPath: mgr.folder.appendingPathComponent("report.zip.zsdownload").path),
                  "nothing is written before the answer")
            let sheetShot = output.deletingPathExtension().appendingPathExtension("sheet.png")
            SelfTest.writeWindowPNG(of: controller, to: sheetShot) { [self] _ in
                // "Allow" is the second button ("Don't Allow" is the default).
                if let sheet { controller.window?.endSheet(sheet, returnCode: .alertSecondButtonReturn) }
                waitDone(count: 1) { [self] in afterFirst() }
            }
        }
    }

    private func afterFirst() {
        let file = mgr.folder.appendingPathComponent("report.zip")
        check(FileManager.default.fileExists(atPath: file.path), "report.zip saved")
        check(!FileManager.default.fileExists(atPath: file.path + ".zsdownload"), "no partial file left")
        let q = Self.quarantine(file)
        let props = (try? file.resourceValues(forKeys: [.quarantinePropertiesKey]))?.quarantineProperties ?? [:]
        let type = props[kLSQuarantineTypeKey as String] as? String
        let source = props[kLSQuarantineDataURLKey as String].map { ($0 as? URL)?.absoluteString ?? "\($0)" }
        let agent = props[kLSQuarantineAgentNameKey as String] as? String
        print("download-test: quarantine xattr=\(q ?? "missing") type=\(type ?? "-") agent=\(agent ?? "-") source=\(source ?? "-")")
        check(q != nil && type == (kLSQuarantineTypeWebDownload as String) && agent == "zerosoft browser", "quarantined as a web download by us")
        check(source == nil && props[kLSQuarantineOriginURLKey as String] == nil, "no URL handed to macOS's quarantine history")
        check(controller.current?.liveWebView?.url?.lastPathComponent == page.lastPathComponent, "page stayed put")
        click("spoof")
        after(1.0) { [self] in
            check(controller.window?.attachedSheet == nil, "same site is not asked twice")
            waitDone(count: 2) { [self] in afterSpoof() }
        }
    }

    private func afterSpoof() {
        let name = mgr.items.first?.name ?? ""
        check(!name.isEmpty && !name.contains("/") && !name.unicodeScalars.contains("\u{202E}"),
              "spoofed name defused: \(name)")
        check(FileManager.default.fileExists(atPath: mgr.folder.appendingPathComponent(name).path), "saved inside the downloads folder")
        check(Self.quarantine(mgr.folder.appendingPathComponent(name)) != nil, "spoofed file quarantined")
        click("zip")
        waitDone(count: 3) { [self] in
            check(mgr.items.first?.name == "report 2.zip", "same name again → report 2.zip, nothing overwritten (got \(mgr.items.first?.name ?? ""))")
            hostlessFrame()
        }
    }

    /// A sandboxed iframe has no host: it must ask even though the page's
    /// site is allowed (an ad could nest one to ride on that consent).
    private func hostlessFrame() {
        controller.current?.liveWebView?.evaluateJavaScript("document.getElementById('sbx').contentWindow.postMessage('go', '*')")
        after(1.5) { [self] in
            let sheet = controller.window?.attachedSheet
            check(sheet != nil, "a hostless iframe asks even on an allowed site")
            if let sheet { controller.window?.endSheet(sheet, returnCode: .alertFirstButtonReturn) }
            after(1.0) { [self] in
                check(!FileManager.default.fileExists(atPath: mgr.folder.appendingPathComponent("frame.bin").path),
                      "refused frame download wrote nothing")
                screenshotList()
            }
        }
    }

    private func screenshotList() {
        do {
            controller.showDownloads(nil)
            after(0.8) { [self] in
                // The PNG can't show popover vibrancy offscreen; the appearance is checked directly.
                let wantDark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                let popDark = controller.downloadsForCapture?.0.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                check(popDark == wantDark, "downloads list follows the \(wantDark ? "dark" : "light") appearance")
                SelfTest.writeWindowPNG(of: controller, to: output) { [self] error in
                    check(error == nil, "screenshot \(output.lastPathComponent)")
                    print("download-test: \(failures == 0 ? "ALL PASS" : "\(failures) FAILED")")
                    let code: Int32 = failures == 0 ? 0 : 1
                    DispatchQueue.main.async { exit(code) }
                }
            }
        }
    }

    private func waitDone(count: Int, tries: Int = 50, then: @escaping () -> Void) {
        let finished = mgr.items.filter { $0.state != .waiting && $0.state != .downloading }.count
        if finished >= count || tries == 0 {
            if tries == 0 { check(false, "download \(count) finished in time") }
            then(); return
        }
        after(0.2) { [self] in waitDone(count: count, tries: tries - 1, then: then) }
    }

    private func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }

    static func buttons(in view: NSView?) -> [NSButton] {
        guard let view else { return [] }
        return (view as? NSButton).map { [$0] } ?? view.subviews.flatMap { buttons(in: $0) }
    }

    static func quarantine(_ url: URL) -> String? {
        let n = getxattr(url.path, "com.apple.quarantine", nil, 0, 0, 0)
        guard n > 0 else { return nil }
        var buf = [UInt8](repeating: 0, count: n)
        _ = getxattr(url.path, "com.apple.quarantine", &buf, n, 0, 0)
        return String(decoding: buf, as: UTF8.self)
    }
}
