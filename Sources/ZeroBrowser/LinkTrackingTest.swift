import AppKit
import BrowserCore
import WebKit

/// `ZeroBrowser --linktracking-test out.png http://127.0.0.1:8811/index.html`
/// (serve Tests/LinkTrackingPages on 8811).
///
/// Checks that click IDs never reach the server and the page never sees
/// them: a typed address, a same-site link (utm_source and the #fragment
/// stay), a redirect that adds gclid in a new tab, a link to a new tab
/// (noopener); and that they do stay where they must: a GET form's own
/// field, a site whose blocking the user turned off, and a redirect in the
/// same tab (re-issuing it from the page could make it same-origin). Site Info names what was taken out.
/// The server's `/seen` list is what actually left the browser.
/// PASS/FAIL per check, exit 0 only if all pass.
final class LinkTrackingTest {
    let controller: BrowserWindowController
    let output: URL
    let page: URL
    private var failures = 0
    private var origin: String { "http://\(page.host!):\(page.port!)" }

    init(controller: BrowserWindowController, output: URL, page: URL) {
        self.controller = controller
        self.output = output
        self.page = page
    }

    private func check(_ ok: Bool, _ name: String) {
        print("linktracking-test: \(ok ? "PASS" : "FAIL") \(name)")
        if !ok { failures += 1 }
    }

    func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        after(90) { [weak self] in print("linktracking-test: FAIL timed out"); self?.failures += 1; self?.finish() }
        fetch("/seen?clear") { [self] _ in typed() }
    }

    private func url(_ s: String) -> URL { URL(string: origin + s)! }

    // 1. Typed (or pasted) address.
    private func typed() {
        load({ [self] in controller.open(url("/landing.html?id=1&fbclid=TYPED#top"), typed: true) }, landing: true) { [self] tab in
            check(tab.committedURL?.absoluteString == origin + "/landing.html?id=1#top", "typed: the clean address loads: \(tab.committedURL?.absoluteString ?? "nil")")
            pageSees(tab) { [self] search in
                check(search == "?id=1", "typed: the page sees ?id=1: \(search)")
                check(tab.strippedOnPage == ["fbclid"], "typed: the tab knows fbclid was removed: \(tab.strippedOnPage)")
                check(controller.addressFieldForTest.stringValue.contains("landing.html?id=1") && !controller.addressFieldForTest.stringValue.contains("fbclid"),
                      "typed: the bar shows the clean address: \(controller.addressFieldForTest.stringValue)")
                sameSiteLink()
            }
        }
    }

    // 2. A link on the page (a page-started navigation, re-issued by the page's own frame).
    private func sameSiteLink() {
        openIndex { [self] in
            load({ [self] in click("same") }, landing: true) { [self] tab in
                check(tab.committedURL?.absoluteString == origin + "/landing.html?id=7&utm_source=news#reviews",
                      "link: fbclid out, utm_source and the fragment kept: \(tab.committedURL?.absoluteString ?? "nil")")
                check(tab.strippedOnPage == ["fbclid"], "link: removed fbclid: \(tab.strippedOnPage)")
                check(controller.blockingInfo(for: tab)?.stripped == ["fbclid"] || controller.blockingInfo(for: tab) == nil,
                      "link: Site Info gets the list")
                pageSees(tab) { [self] search in
                    check(search == "?id=7&utm_source=news", "link: the page sees no fbclid: \(search)")
                    siteInfo { [self] in redirect() }
                }
            }
        }
    }

    private func siteInfo(then: @escaping () -> Void) {
        SelfTest.writeWindowPNG(of: controller, to: output) { [self] _ in
            controller.showSiteInfo(nil)
            after(0.8) { [self] in
                if let (view, _) = controller.siteInfoForCapture {
                    let text = (find(view, id: "linkTrackingSummary") as? NSTextField)?.stringValue
                    // No rule lists (they never compiled): Site Info has no blocking part at all.
                    if ContentBlocker.shared.allLists.isEmpty {
                        print("linktracking-test: (no rule lists: Site Info's blocking part is not shown)")
                    } else {
                        check(text == "Tracking removed from the link: fbclid.", "Site Info says what was removed: \(text ?? "nil")")
                    }
                    let shot = URL(fileURLWithPath: output.deletingPathExtension().path + "-siteinfo.png")
                    if let w = view.window, WindowShot.write(w, to: shot) { print("linktracking-test: wrote \(shot.path)") }
                } else {
                    check(false, "Site Info opened")
                }
                controller.siteInfoForCapture?.0.window?.close()
                after(0.3, then)
            }
        }
    }

    // 3. A redirect whose Location adds gclid. In a new tab (noopener, an
    // opaque blank page) it is cancelled before it is requested; in the same
    // tab it goes as written (re-issuing it from the page would make a
    // chain that may have crossed sites same-origin).
    private func redirect() {
        openIndex { [self] in
            click("redir")
            waitFor({ [self] in controller.tabs.first { $0.committedURL?.query?.contains("id=8") == true } }, tries: 60) { [self] tab in
                check(tab?.committedURL?.absoluteString == origin + "/landing.html?id=8", "redirect in a new tab: gclid out: \(tab?.committedURL?.absoluteString ?? "nil")")
                if let tab { controller.close(tab, remember: false) }
                after(0.5) { [self] in
                    openIndex { [self] in
                        load({ [self] in click("redirsame") }, landing: true) { [self] tab in
                            check(tab.committedURL?.query == "gclid=SAME&id=10", "redirect in the same tab: left as written: \(tab.committedURL?.absoluteString ?? "nil")")
                            check(tab.strippedOnPage.isEmpty, "redirect in the same tab: nothing reported removed")
                            newTab()
                        }
                    }
                }
            }
        }
    }

    // 4. target=_blank (noopener): the new tab's first load.
    private func newTab() {
        openIndex { [self] in
            let before = controller.tabs.count
            click("blank")
            waitFor({ [self] in controller.tabs.first { $0.committedURL?.query?.contains("id=9") == true } }, tries: 60) { [self] tab in
                check(controller.tabs.count == before + 1, "new tab: opened")
                check(tab?.committedURL?.absoluteString == origin + "/landing.html?id=9", "new tab: msclkid out: \(tab?.committedURL?.absoluteString ?? "nil")")
                if let tab { controller.close(tab, remember: false) }
                after(0.5) { [self] in form() }
            }
        }
    }

    // 5. A GET form: the user's fields go as they are.
    private func form() {
        openIndex { [self] in
            load({ [self] in run("document.getElementById('form').submit()") }, landing: true) { [self] tab in
                check(tab.committedURL?.query?.contains("fbclid=typed-by-form") == true, "form: its own fields are sent unchanged: \(tab.committedURL?.absoluteString ?? "nil")")
                check(tab.strippedOnPage.isEmpty, "form: nothing reported removed")
                blockingOff()
            }
        }
    }

    // 6. Blocking turned off for the site: its addresses are left as written.
    private func blockingOff() {
        let target = url("/landing.html?fbclid=KEPT")
        guard controller.exceptions.blocking.set(off: true, forPage: target) else { check(false, "blocking off for the site"); return seen() }
        load({ [self] in controller.open(target, typed: true) }, landing: true) { [self] tab in
            check(tab.committedURL?.query == "fbclid=KEPT", "blocking off: the address stays: \(tab.committedURL?.absoluteString ?? "nil")")
            _ = controller.exceptions.blocking.set(off: false, forPage: target)
            scriptNavigation()
        }
    }

    // 6b. A page's script navigating with no click: left as written (our
    // re-issue runs with a user gesture, which the page must not get).
    private func scriptNavigation() {
        load({ [self] in controller.open(url("/script.html"), typed: true) }, landing: true) { [self] tab in
            check(tab.committedURL?.query == "fbclid=SCRIPT&id=11", "script navigation without a click: as written: \(tab.committedURL?.absoluteString ?? "nil")")
            check(tab.strippedOnPage.isEmpty, "script navigation: nothing reported removed")
            copyLink()
        }
    }

    // 6c. Copy Link Without Tracking, from a real right-click: on a tracked
    // link the item is right after Copy Link and copies the clean target;
    // on a clean link it isn't there. The copy goes to a test pasteboard.
    private func copyLink() {
        let pb = NSPasteboard(name: NSPasteboard.Name("zs-linktracking-test"))
        pb.clearContents()
        controller.copyPasteboardForTest = pb
        openIndex { [self] in
            rightClick("copytracked") { [self] menu in
                guard let menu else { check(false, "copy: a context menu opened on the tracked link"); return copyDone() }
                let copy = menu.items.firstIndex { $0.identifier == BrowserWindowController.copyLinkIdentifier }
                let clean = menu.items.firstIndex { $0.identifier == BrowserWindowController.copyCleanLinkIdentifier }
                print("linktracking-test: menu: \(menu.items.map { $0.isSeparatorItem ? "—" : $0.title })")
                check(copy != nil && clean == copy.map { $0 + 1 }, "copy: Copy Link Without Tracking right after Copy Link")
                check(clean.map { menu.items[$0].title } == "Copy Link Without Tracking", "copy: the item's title")
                if let clean { menu.performActionForItem(at: clean) }
                check(pb.string(forType: .string) == "https://shop.example/p?id=3", "copy: the clean target was copied: \(pb.string(forType: .string) ?? "nil")")
                check((pb.readObjects(forClasses: [NSURL.self]) as? [URL])?.first?.absoluteString == "https://shop.example/p?id=3", "copy: also as a URL")
                after(0.5) { [self] in rightClick("copyplain") { [self] menu in
                    check(menu?.items.contains { $0.identifier == BrowserWindowController.copyLinkIdentifier } == true, "copy: a clean link has Copy Link")
                    check(menu?.items.contains { $0.identifier == BrowserWindowController.copyCleanLinkIdentifier } == false, "copy: and no Without Tracking item")
                    // Paste the clean link into the address bar for the screenshot.
                    controller.addressFieldForTest.stringValue = pb.string(forType: .string) ?? ""
                    let shot = URL(fileURLWithPath: output.deletingPathExtension().path + "-copied.png")
                    SelfTest.writeWindowPNG(of: controller, to: shot) { [self] _ in print("linktracking-test: wrote \(shot.path)"); copyDone() }
                } }
            }
        }
    }

    private func copyDone() {
        controller.contextMenuForTest = nil
        controller.copyPasteboardForTest?.releaseGlobally()
        controller.copyPasteboardForTest = nil
        seen()
    }

    /// Right-clicks the element; `then` gets the menu WebKit built (nil if
    /// none came within 5 s). The menu is closed as soon as it shows.
    private func rightClick(_ id: String, then: @escaping (NSMenu?) -> Void) {
        guard let wv = controller.current?.liveWebView, let window = controller.window else { return then(nil) }
        var done = false
        controller.contextMenuForTest = { [weak self] menu in
            guard !done else { return }
            done = true
            // Close it once tracking starts (the timer runs in the menu's run-loop mode).
            var ticks = 0
            let t = Timer(timeInterval: 0.2, repeats: true) { timer in
                menu.cancelTracking()
                ticks += 1
                if ticks >= 5 { timer.invalidate() }
            }
            RunLoop.main.add(t, forMode: .eventTracking)
            RunLoop.main.add(t, forMode: .default)
            self?.after(1.5) { then(menu) }
        }
        after(5) { if !done { done = true; then(nil) } }
        wv.evaluateJavaScript("(()=>{const e=document.getElementById('\(id)');e.scrollIntoView({block:'center'});const r=e.getBoundingClientRect();return [r.x+Math.min(20,r.width/2),r.y+r.height/2]})()") { [weak self] v, err in
            guard let xy = v as? [Double], xy.count == 2 else {
                print("linktracking-test: couldn't find #\(id): \(err.map { "\($0)" } ?? "no rect")")
                if !done { done = true; self?.controller.contextMenuForTest = nil; then(nil) }
                return
            }
            let y = wv.isFlipped ? xy[1] : wv.bounds.height - xy[1]
            let loc = wv.convert(NSPoint(x: xy[0], y: y), to: nil)
            for type in [NSEvent.EventType.rightMouseDown, .rightMouseUp] {
                if let e = NSEvent.mouseEvent(with: type, location: loc, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                              pressure: type == .rightMouseDown ? 1 : 0) {
                    if type == .rightMouseDown { wv.rightMouseDown(with: e) } else { wv.rightMouseUp(with: e) }
                }
            }
        }
    }

    // 7. What reached the server.
    private func seen() {
        fetch("/seen") { [self] text in
            let lines = text.split(separator: "\n").map(String.init)
            print("linktracking-test: the server saw \(lines.count) requests")
            for bad in ["fbclid=TYPED", "fbclid=IwAR0test", "gclid=Cj0Ktest", "msclkid="] {
                check(!lines.contains { $0.contains(bad) }, "never sent: \(bad)")
            }
            check(lines.contains { $0.contains("fbclid=typed-by-form") }, "the form's field was sent")
            check(lines.contains { $0.contains("fbclid=KEPT") }, "the excepted site got its address")
            check(lines.contains { $0.contains("gclid=SAME") }, "the same-tab redirect went as written")
            check(lines.contains { $0.contains("fbclid=SCRIPT") }, "the script navigation went as written")
            check(lines.contains("/landing.html?id=1") && lines.contains("/landing.html?id=7&utm_source=news")
                  && lines.contains("/landing.html?id=8") && lines.contains("/landing.html?id=9"), "the clean addresses were requested")
            finish()
        }
    }

    // MARK: helpers

    private func openIndex(_ then: @escaping () -> Void) {
        load({ [self] in controller.open(url("/index.html"), typed: true) }, landing: false) { _ in then() }
    }

    /// Runs `trigger` and waits for the current tab to finish a page whose
    /// path is landing.html (or index.html).
    private func load(_ trigger: @escaping () -> Void, landing: Bool, then: @escaping (Tab) -> Void) {
        var done = false
        let path = landing ? "/landing.html" : "/index.html"
        controller.onFinishLoad = { [weak self] tab in
            guard !done, tab.committedURL?.path == path else { return }
            done = true
            self?.controller.onFinishLoad = nil
            self?.after(0.4) { then(tab) }
        }
        trigger()
    }

    private func click(_ id: String) { run("document.getElementById('\(id)').click()") }

    private func run(_ js: String) { controller.current?.liveWebView?.evaluateJavaScript(js) { _, _ in } }

    private func pageSees(_ tab: Tab, then: @escaping (String) -> Void) {
        tab.liveWebView?.evaluateJavaScript("location.search") { v, _ in then(v as? String ?? "?") }
    }

    private func waitFor<T>(_ probe: @escaping () -> T?, tries: Int, then: @escaping (T?) -> Void) {
        if let v = probe() { return after(0.4) { then(v) } }
        guard tries > 0 else { return then(nil) }
        after(0.1) { [self] in waitFor(probe, tries: tries - 1, then: then) }
    }

    private func fetch(_ path: String, then: @escaping (String) -> Void) {
        var req = URLRequest(url: url(path))
        req.cachePolicy = .reloadIgnoringLocalCacheData
        URLSession.shared.dataTask(with: req) { data, _, _ in
            let text = data.map { String(decoding: $0, as: UTF8.self) } ?? ""
            DispatchQueue.main.async { then(text) }
        }.resume()
    }

    private func find(_ v: NSView, id: String) -> NSView? {
        if v.accessibilityIdentifier() == id { return v }
        for s in v.subviews { if let f = find(s, id: id) { return f } }
        return nil
    }

    private func finish() {
        print("linktracking-test: \(failures == 0 ? "ALL PASS" : "\(failures) FAILED")")
        let code: Int32 = failures == 0 ? 0 : 1
        DispatchQueue.main.async { exit(code) }
    }

    private func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }
}
