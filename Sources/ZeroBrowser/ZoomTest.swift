import AppKit
import BrowserCore
import WebKit

/// `ZeroBrowser --zoom-file tmp.json --zoom-test out.png http://127.0.0.1:PORT/index.html`
/// (serve Tests/ZoomPages). Drives ⌘= / ⌘− / ⌘0 through the same key path as
/// a person and checks: the page never sees them, the zoom is per site and
/// follows to other tabs on that site, other sites and the start page stay at
/// 100%, the address bar shows the percentage, the file holds only the site
/// (0600), and Clear History forgets it. Prints PASS/FAIL per check, exits 0
/// only if all pass.
final class ZoomTest {
    let controller: BrowserWindowController
    let output: URL
    let page: URL
    let file: URL?
    /// A local server that accepts and never answers (`--zoom-hang-url`).
    var hangURL: URL?
    private var failures = 0
    private let mgr = ZoomManager.shared

    init(controller: BrowserWindowController, output: URL, page: URL, file: URL?) {
        self.controller = controller
        self.output = output
        self.page = page
        self.file = file
    }

    private func check(_ ok: Bool, _ name: String) {
        print("zoom-test: \(ok ? "PASS" : "FAIL") \(name)")
        if !ok { failures += 1 }
    }

    private var wv: WKWebView? { controller.current?.liveWebView }
    private var zoom: Double { Double(wv?.pageZoom ?? -1) }
    private var badge: String? { controller.zoomButton.isHidden ? nil : controller.zoomButton.title }

    /// A key event through NSApp.sendEvent, the path real typing takes.
    private func send(_ chars: String, keyCode: UInt16, mods: NSEvent.ModifierFlags, consumed: () -> Bool = { false }) {
        guard let window = controller.window,
              let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: ProcessInfo.processInfo.systemUptime,
                                       windowNumber: window.windowNumber, context: nil,
                                       characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: keyCode) else { return }
        NSApp.sendEvent(e)
        if NSApp.keyWindow !== window, !consumed() {
            // Headless: AppKit drops key events after the monitors. Deliver as the window would.
            if !window.performKeyEquivalent(with: e) { window.firstResponder?.keyDown(with: e) }
        }
    }

    private func key(_ chars: String, _ code: UInt16, shift: Bool = false) {
        let before = zoom
        send(chars, keyCode: code, mods: shift ? [.command, .shift] : .command) { [self] in zoom != before }
    }

    func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in
            print("zoom-test: FAIL timed out"); self?.failures += 1; self?.finish()
        }
        check(mgr.zoom.isEmpty, "starts with no saved zoom")
        let view = NSApp.mainMenu?.items.first { $0.submenu?.title == "View" }?.submenu
        check(["Actual Size", "Zoom In", "Zoom Out"].allSatisfy { t in view?.items.contains { $0.title == t } == true }, "View menu has Actual Size, Zoom In, Zoom Out")
        load(page) { [self] in keys() }
    }

    private func keys() {
        guard let wv else { check(false, "page loaded"); return finish() }
        check(badge == nil && zoom == 1, "100% and no badge on a fresh site")
        controller.window?.makeFirstResponder(wv)
        // Control: the same path delivers ⌘K to the page, so the checks below can fail.
        send("k", keyCode: 40, mods: .command)
        after(0.4) { [self] in
            wv.evaluateJavaScript("JSON.stringify(seenKeys)") { [self] v, _ in
                check((v as? String ?? "").contains("cmd+k"), "control: the page sees ⌘K sent the same way (saw \(v as? String ?? "?"))")
                wv.evaluateJavaScript("seenKeys = []; [innerWidth, devicePixelRatio]") { [self] v, _ in
                    let before = v as? [Double] ?? []
                    controller.window?.makeFirstResponder(wv)
                    key("=", 24)
                    check(abs(zoom - 1.1) < 0.001, "⌘= zooms to 110% (got \(zoom))")
                    key("+", 24, shift: true)
                    check(abs(zoom - 1.25) < 0.001, "⌘+ zooms to 125% (got \(zoom))")
                    key("-", 27)
                    key("=", 24)
                    check(abs(zoom - 1.25) < 0.001, "⌘− then ⌘= is back at 125% (got \(zoom))")
                    check(badge == "125%", "address bar shows 125% (got \(badge ?? "nil"))")
                    after(0.4) { [self] in
                        wv.evaluateJavaScript("[JSON.stringify(seenKeys), innerWidth, devicePixelRatio]") { [self] v, _ in
                            let r = v as? [Any] ?? []
                            check((r.first as? String) == "[]", "the page never saw the zoom keys (saw \(r.first ?? "?"))")
                            let w = (r.count > 1 ? r[1] as? Double : nil) ?? 0
                            // Informational: what a page can tell about zoom.
                            print("zoom-test: info innerWidth \(before.first ?? 0) -> \(w), devicePixelRatio \(before.last ?? 0) -> \((r.count > 2 ? r[2] as? Double : nil) ?? 0)")
                            check(w > 0 && before.first.map { w < $0 } == true, "the page lays out narrower at 125%")
                            check(abs(mgr.factor(for: page) - 1.25) < 0.001, "125% remembered for the site")
                            shoot(suffix: "-zoomed") { [self] in duringLoad() }
                        }
                    }
                }
            }
        }
    }

    /// ⌘+ while a link to another site is still loading belongs to the
    /// page on screen, not to the site that hasn't answered yet.
    private func duringLoad() {
        guard let hangURL else { print("zoom-test: SKIP zoom during a pending load (no --zoom-hang-url)"); return saved() }
        controller.open(hangURL, typed: true)
        after(0.8) { [self] in
            let pendingSite = SiteZoom.siteKey(hangURL) ?? "?"
            check(wv?.isLoading == true && wv?.url?.port == hangURL.port, "a load to a server that never answers is pending")
            controller.zoom(.zoomIn)
            check(abs(mgr.factor(for: page) - 1.5) < 0.001, "⌘+ during the load is saved for the page on screen (\(mgr.factor(for: page)))")
            check(mgr.zoom.sites[pendingSite] == nil, "nothing saved for the site still loading (\(pendingSite))")
            check(badge == "150%", "badge shows 150% (got \(badge ?? "nil"))")
            wv?.stopLoading()
            controller.zoom(.zoomOut)
            after(0.5) { [self] in
                check(abs(zoom - 1.25) < 0.001 && mgr.zoom.sites[pendingSite] == nil, "stopped: still the first site, at 125%")
                saved()
            }
        }
    }

    private func saved() {
        mgr.flush()
        if let file {
            let attrs = try? FileManager.default.attributesOfItem(atPath: file.path)
            check((attrs?[.posixPermissions] as? NSNumber)?.intValue == 0o600, "zoom file is 0600")
            let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
            let site = SiteZoom.siteKey(page) ?? "?"
            check(text.contains("\"\(site)\"") && !text.contains("index.html"), "file holds the site only, not the page (\(text.count) bytes)")
        } else {
            check(false, "--zoom-file given")
        }
        // Another page on the same site, in a new tab: opens at 125%.
        var c = URLComponents(url: page, resolvingAgainstBaseURL: false)!
        c.query = "second"
        let samePage = c.url!
        let first = controller.current
        whenLoaded { [self] in
            check(abs(zoom - 1.25) < 0.001 && badge == "125%", "another tab on the same site opens at 125% (got \(zoom))")
            key("-", 27)
            check(abs(zoom - 1.1) < 0.001, "⌘− in the second tab: 110%")
            check(abs((first?.liveWebView?.pageZoom ?? 0) - 1.1) < 0.001, "the first tab on that site follows to 110%")
            otherSite()
        }
        controller.addTab(url: samePage)
    }

    private func otherSite() {
        // Same server, another host name: another site.
        var c = URLComponents(url: page, resolvingAgainstBaseURL: false)!
        c.host = c.host == "localhost" ? "127.0.0.1" : "localhost"
        load(c.url!) { [self] in
            check(zoom == 1 && badge == nil, "another site in the same tab opens at 100% (got \(zoom))")
            controller.goBack(nil)
            after(1.0) { [self] in
                check(abs(zoom - 1.1) < 0.001 && badge == "110%", "Back to the zoomed site: 110% again (got \(zoom))")
                startPage()
            }
        }
    }

    private func startPage() {
        let count = mgr.zoom.sites.count
        let tab = controller.addTab(url: nil)
        after(0.8) { [self] in
            check(tab.showsStartPage && zoom == 1 && badge == nil, "the start page opens at 100%")
            controller.zoom(.zoomIn)
            check(abs(zoom - 1.1) < 0.001 && badge == "110%", "the start page zooms for this tab")
            check(mgr.zoom.sites.count == count, "zooming the start page saves nothing")
            shoot(suffix: "-start") { [self] in
                controller.closeTab(nil)
                after(0.5) { [self] in actualSize() }
            }
        }
    }

    private func actualSize() {
        guard let wv else { return finish() }
        controller.window?.makeFirstResponder(wv)
        key("0", 29)
        check(zoom == 1 && badge == nil, "⌘0: 100% and the badge goes (got \(zoom))")
        check(mgr.zoom.isEmpty, "100% is not stored")
        check(controller.tabs.allSatisfy { ($0.liveWebView?.pageZoom ?? 1) == 1 }, "every tab on that site back to 100%")
        // Badge click resets too.
        controller.zoom(.zoomIn); controller.zoom(.zoomIn)
        check(badge == "125%", "zoomed again to 125% (got \(badge ?? "nil"))")
        controller.zoomButton.performClick(nil)
        check(zoom == 1 && badge == nil, "clicking the badge resets to 100%")
        controller.zoom(.zoomOut)
        check(abs(zoom - 0.9) < 0.001 && badge == "90%", "⌘− below 100%: 90%")
        for _ in 0..<20 { controller.zoom(.zoomOut) }
        check(abs(zoom - 0.5) < 0.001, "zoom out stops at 50%")
        for _ in 0..<30 { controller.zoom(.zoomIn) }
        check(abs(zoom - 3) < 0.001, "zoom in stops at 300%")
        clear()
    }

    private func clear() {
        forgetSite()
        controller.zoom(.zoomIn)
        mgr.flush()
        HistoryManager.shared.clear(since: nil)
        mgr.flush()
        check(mgr.zoom.isEmpty, "Clear History forgets every site's zoom")
        check(controller.tabs.allSatisfy { ($0.liveWebView?.pageZoom ?? 1) == 1 }, "open tabs drop back to 100%")
        check(badge == nil, "badge gone after Clear History")
        if let file { check(!FileManager.default.fileExists(atPath: file.path), "zoom file deleted") }
        // A range clear keeps older settings.
        controller.zoom(.zoomIn)
        HistoryManager.shared.clear(since: Date().addingTimeInterval(3600))
        check(!mgr.zoom.isEmpty, "clearing a later range keeps this zoom")
        HistoryManager.shared.clear(since: Date().addingTimeInterval(-3600))
        check(mgr.zoom.isEmpty, "clearing the last hour forgets it")
        // Zoomed again for the dark/light screenshot of the badge.
        controller.zoom(.zoomIn); controller.zoom(.zoomIn); controller.zoom(.zoomIn)
        finish()
    }

    /// ⇧⌫ on the last history page of a site forgets its zoom too.
    private func forgetSite() {
        let hm = HistoryManager.shared
        guard hm.enabled else { print("zoom-test: SKIP forget site (no --history-file)"); return }
        let site = SiteZoom.siteKey(page)
        let urls = hm.history.entries.values.map(\.url).filter { SiteZoom.siteKey(URL(string: $0)) == site }
        check(!urls.isEmpty, "history recorded the zoomed site (\(urls.count) pages)")
        check(!mgr.zoom.isEmpty, "zoom saved before forgetting")
        for u in urls.dropLast() { hm.remove(url: u) }
        check(urls.count < 2 || !mgr.zoom.isEmpty, "forgetting one page of the site keeps its zoom")
        if let last = urls.last { hm.remove(url: last) }
        check(mgr.zoom.isEmpty, "forgetting the site's last page forgets its zoom")
        check(zoom == 1, "and the tab drops back to 100% (got \(zoom))")
    }

    private func finish() {
        print("zoom-test: \(failures == 0 ? "ALL PASS" : "\(failures) FAILED")")
        let code: Int32 = failures == 0 ? 0 : 1
        mgr.flush()
        DispatchQueue.main.async { exit(code) }
    }

    // MARK: Helpers

    private func shoot(suffix: String, then: @escaping () -> Void) {
        let base = output.deletingPathExtension().path
        let url = URL(fileURLWithPath: base + suffix + ".png")
        SelfTest.writeWindowPNG(of: controller, to: url) { error in
            if let error { print("zoom-test: screenshot failed \(error)") } else { print("zoom-test: wrote \(url.path)") }
            then()
        }
    }

    private func whenLoaded(_ then: @escaping () -> Void) {
        var done = false
        controller.onFinishLoad = { [weak self] _ in
            guard !done else { return }
            done = true
            self?.controller.onFinishLoad = nil
            self?.after(0.3, then)
        }
    }

    private func load(_ url: URL, then: @escaping () -> Void) {
        whenLoaded(then)
        controller.open(url, typed: true)
    }

    private func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }
}
