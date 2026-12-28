import AppKit
import BrowserCore
import WebKit

/// `ZeroBrowser --popup-test out.png http://127.0.0.1:PORT/index.html`
/// (serve Tests/PopupPages with `scripts/serve-test-pages.py DIR PORT`, so
/// `localhost` reaches it too: the page embeds a cross-origin "ad" frame from
/// there). Clicks are real mouse events sent through the window, so WebKit
/// sees a user gesture exactly as from a person.
final class PopupTest {
    let controller: BrowserWindowController
    let output: URL
    let page: URL
    private var failures = 0
    private var main: Tab?

    init(controller: BrowserWindowController, output: URL, page: URL) {
        self.controller = controller
        self.output = output
        self.page = TestPages.fresh(page)
    }

    private func check(_ ok: Bool, _ name: String) {
        print("popup-test: \(ok ? "PASS" : "FAIL") \(name)")
        if !ok { failures += 1 }
    }

    func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        DispatchQueue.main.asyncAfter(deadline: .now() + 150) { [weak self] in
            print("popup-test: FAIL timed out"); self?.failures += 1; self?.finish()
        }
        print("popup-test: gesture flag available: \(PopupBlocker.hasGestureFlag)")
        main = controller.current
        load(page, in: main) { [self] in after(1.0) { [self] in blockedOnLoad() } }
    }

    // MARK: Steps

    private func blockedOnLoad() {
        guard let main else { return finish() }
        let gate = main.popupGate
        check(controller.tabs.count == 1, "no tab opened by onload, timer, script click, ad frame or sandboxed frame (tabs: \(controller.tabs.count))")
        check(gate.blockedCount == 5, "5 popups listed as blocked (got \(gate.blockedCount): \(gate.blocked.map(\.url)))")
        check(gate.blocked.contains { $0.frameHost == "localhost" && $0.url.contains("frame") }, "the ad frame's popup names the frame's site")
        check(!controller.popupButton.isHidden, "popup button shown")
        let menu = controller.popupMenu(for: main)
        let titles = menu.items.map(\.title)
        print("popup-test: menu \(titles)")
        check(titles.first == "5 pop-ups blocked", "menu header counts the blocked popups")
        check(titles.contains { $0.contains("(from localhost)") }, "menu names the frame that asked")
        check(titles.contains { $0 == "Open sandboxed.example (from a sandboxed frame)" }, "menu names a sandboxed frame as such")
        check(titles.contains { $0 == "Open prize.example/you-won%E2%80%AEtxt.exe" }, "host first; a bidi override in the address shows escaped, not applied")
        check(titles.contains { $0 == "Open 127.0.0.1:8771/target.html?onload" }, "the page's own popup has no frame note")
        check(titles.last == "Always Allow Pop-ups from 127.0.0.1", "allow-site item")
        shoot(suffix: "-blocked") { [self] in clickOne() }
    }

    private func clickOne() {
        click("one") { [self] in
            after(1.2) { [self] in
                guard let main else { return finish() }
                check(controller.tabs.count == 2, "one click opened exactly one tab (tabs: \(controller.tabs.count))")
                guard controller.tabs.count == 2 else {
                    main.liveWebView?.evaluateJavaScript("JSON.stringify(window.__clicks)") { [self] r, _ in
                        print("popup-test: page saw \(String(describing: r)); key=\(controller.window?.isKeyWindow ?? false) flipped=\(main.liveWebView?.isFlipped ?? false)")
                        finish()
                    }
                    return
                }
                let popup = controller.tabs[1]
                check(controller.current === popup, "the clicked popup is in front")
                check(popup.openedByPage && popup.opener === main, "popup tab remembers its opener")
                check(popup.popupGate.blockedCount == 1, "the popup's own onload popup was blocked (\(popup.popupGate.blockedCount))")
                popup.liveWebView?.evaluateJavaScript("window.__hasOpener") { [self] r, _ in
                    check((r as? Bool) == true, "popup has window.opener (OAuth can report back)")
                    main.liveWebView?.evaluateJavaScript("JSON.stringify([window.__w !== null, window.__msgs])") { [self] r, _ in
                        let s = r as? String ?? ""
                        check(s.hasPrefix("[true"), "window.open returned a window to the page (\(s))")
                        check(s.contains("token-from-popup"), "opener received the popup's postMessage")
                        // The suspender must not put either side to sleep meanwhile.
                        check(main.activity(id: 0, isCurrent: false).isPlayingMedia, "opener with a live popup stays awake")
                        shoot(suffix: "") { [self] in popupCloses(popup) }
                    }
                }
            }
        }
    }

    private func popupCloses(_ popup: Tab) {
        popup.liveWebView?.evaluateJavaScript("window.close()") { [self] _, _ in
            after(0.8) { [self] in
                check(controller.tabs.count == 1, "window.close() closed the popup tab")
                check(controller.current === main, "focus went back to the opener")
                main?.liveWebView?.evaluateJavaScript("window.__w.closed") { [self] r, _ in
                    check((r as? Bool) == true, "opener sees the popup closed")
                    burst()
                }
            }
        }
    }

    private func burst() {
        let before = main?.popupGate.blockedCount ?? 0
        after(1.1) { [self] in // a fresh click budget
            click("three") { [self] in
                after(1.0) { [self] in
                    check(controller.tabs.count == 2, "a click calling window.open 3x opened one tab (tabs: \(controller.tabs.count))")
                    check((main?.popupGate.blockedCount ?? 0) - before == 2, "the other two are listed as blocked")
                    closeExtraTabs()
                    after(1.1) { [self] in link() }
                }
            }
        }
    }

    private func link() {
        click("link") { [self] in
            after(1.0) { [self] in
                check(controller.tabs.count == 2, "a clicked target=_blank link opens a tab")
                closeExtraTabs()
                userTabIgnoresClose()
            }
        }
    }

    private func userTabIgnoresClose() {
        main?.liveWebView?.evaluateJavaScript("window.close()") { [self] _, _ in
            after(0.6) { [self] in
                check(controller.tabs.count == 1 && controller.current === main, "a tab the user opened can't be closed by its page")
                openFromMenu()
            }
        }
    }

    private func openFromMenu() {
        guard let main else { return finish() }
        let menu = controller.popupMenu(for: main)
        // The list keeps the newest 5: the burst's last popup is on top.
        check(menu.items.first?.title == "7 pop-ups blocked", "menu counts all 7 blocked on this page")
        check(menu.items.contains { $0.title == "and 2 more" }, "older ones are counted, not listed")
        guard let item = menu.items.first(where: { $0.title.contains("target.html?burst=2") }) else {
            check(false, "menu lists the burst popup"); return allowSite()
        }
        let listed = main.popupGate.blocked.count
        controller.openBlockedPopup(item)
        after(1.0) { [self] in
            check(controller.tabs.count == 2 && controller.current !== main, "Open from the menu opens the address in a new tab")
            check(main.popupGate.blocked.count == listed - 1, "the opened entry leaves the list")
            controller.current?.liveWebView?.evaluateJavaScript("[location.search, window.opener === null]") { [self] r, _ in
                let a = r as? [Any]
                check((a?.first as? String) == "?burst=2" && (a?.last as? Bool) == true, "it loads the address with no opener (\(String(describing: r)))")
                closeExtraTabs()
                allowSite()
            }
        }
    }

    private func allowSite() {
        controller.togglePopupException(nil)
        check(controller.exceptions.popups.isAllowed("127.0.0.1"), "Always Allow stores the site (memory)")
        load(page, in: main) { [self] in
            after(1.0) { [self] in
                // onload, timer and script click: 3 background tabs. The
                // exception is the page's: the ad frame and the sandboxed
                // frame still need a click.
                check(controller.tabs.count == 4, "allowed site: the page's script popups open (tabs: \(controller.tabs.count))")
                check(controller.current === main, "they open in the background, the page stays in front")
                let left = main?.popupGate.blocked.map(\.url) ?? []
                check(main?.popupGate.blockedCount == 2 && left.contains { $0.contains("frame") } && left.contains { $0.contains("sandboxed") },
                      "third-party and sandboxed frames stay blocked on an allowed site (\(left))")
                check(!controller.popupButton.isHidden && (controller.popupButton.toolTip ?? "").hasSuffix("Pop-ups allowed for 127.0.0.1"), "button shows the site is allowed (\(controller.popupButton.toolTip ?? ""))")
                closeExtraTabs()
                controller.togglePopupException(nil)
                check(!controller.exceptions.popups.isAllowed("127.0.0.1"), "Block Pop-ups revokes it")
                quietPage()
            }
        }
    }

    private func quietPage() {
        var c = URLComponents(url: page, resolvingAgainstBaseURL: false)!
        c.query = "quiet"
        load(c.url!, in: main) { [self] in
            check(main?.popupGate.blockedCount == 0 && controller.popupButton.isHidden, "a new page clears the list (it had 2) and hides the button")
            tabBomb()
        }
    }

    /// Even an allowed site stops at the burst limit.
    private func tabBomb() {
        controller.exceptions.popups.allow("127.0.0.1")
        // The allowed-site step used part of the window's budget.
        after(PopupBurst.window + 0.5) { [self] in bomb() }
    }

    private func bomb() {
        main?.liveWebView?.evaluateJavaScript("for (let i = 0; i < 40; i++) window.open('/target.html?bomb=' + i)") { [self] _, _ in
            after(1.5) { [self] in
                check(controller.tabs.count == 1 + PopupBurst.limit, "tab bomb capped at \(PopupBurst.limit) (tabs: \(controller.tabs.count))")
                check(main?.popupGate.blockedCount == 40 - PopupBurst.limit, "the rest are listed as blocked")
                controller.exceptions.popups.revoke("127.0.0.1")
                closeExtraTabs()
                after(PopupBurst.window + 0.5) { [self] in tabnabbing() }
            }
        }
    }

    /// A popup sends its opener to another page and closes itself: the
    /// browser must not put the opener (now on that page) in front.
    private func tabnabbing() {
        guard let main else { return finish() }
        let other = controller.makeTab(selecting: false, at: 0) // a tab of the user's, left of the opener
        other.load(nil)
        click("one") { [self] in
            after(1.0) { [self] in
                guard controller.tabs.count == 3, let popup = controller.current, popup !== main, popup.openedByPage else {
                    check(false, "click opened the popup for the tabnabbing check (tabs: \(controller.tabs.count))"); return finish()
                }
                popup.liveWebView?.evaluateJavaScript("opener.location = 'http://localhost:' + location.port + '/target.html?nabbed'; window.close()") { [self] _, _ in
                    after(1.0) { [self] in
                        check(controller.tabs.count == 2, "the popup closed itself")
                        check(controller.current === other, "focus does not jump to an opener the popup sent elsewhere")
                        check(main.liveWebView?.url?.query == "nabbed", "(the opener did navigate)")
                        controller.close(other, remember: false)
                        signInReload()
                    }
                }
            }
        }
    }

    /// The usual sign-in ending: the popup reloads its opener (same site,
    /// slow) and closes. Focus must go back to the opener.
    private func signInReload() {
        guard let main else { return finish() }
        let other = controller.makeTab(selecting: false, at: 0)
        other.load(nil)
        load(page, in: main) { [self] in
            after(1.1) { [self] in
                click("one") { [self] in
                    after(1.0) { [self] in
                        guard controller.tabs.count == 3, let popup = controller.current, popup !== main else {
                            check(false, "click opened the sign-in popup (tabs: \(controller.tabs.count))"); return finish()
                        }
                        popup.liveWebView?.evaluateJavaScript("opener.location = '/slow.html?after-sign-in'; window.close()") { [self] _, _ in
                            after(1.0) { [self] in
                                check(controller.tabs.count == 2, "the sign-in popup closed itself")
                                check(controller.current === main, "focus returns to an opener reloading its own site, even if slow")
                                finish()
                            }
                        }
                    }
                }
            }
        }
    }

    private func finish() {
        print("popup-test: \(failures == 0 ? "ALL PASS" : "\(failures) FAILED")")
        let code: Int32 = failures == 0 ? 0 : 1
        DispatchQueue.main.async { exit(code) }
    }

    // MARK: Helpers

    private func closeExtraTabs() {
        for t in controller.tabs where t !== main { controller.close(t, remember: false) }
        if let main, controller.current !== main { controller.select(main) }
    }

    /// A real mouse click (down + up) at the center of element `id`.
    private func click(_ id: String, then: @escaping () -> Void) {
        guard let wv = controller.current?.liveWebView, let window = controller.window else { return finish() }
        let js = "(() => { const r = document.getElementById('\(id)').getBoundingClientRect(); return [r.x + r.width / 2, r.y + r.height / 2]; })()"
        wv.evaluateJavaScript(js) { r, _ in
            guard let p = r as? [Double], p.count == 2 else { print("popup-test: no element \(id)"); return then() }
            let inView = NSPoint(x: p[0], y: wv.isFlipped ? p[1] : wv.bounds.height - p[1])
            let loc = wv.convert(inView, to: nil)
            // Straight to the web view: this headless session never has a key
            // window, and AppKit drops the first click on a window that isn't.
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let e = NSEvent.mouseEvent(with: type, location: loc, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                              pressure: type == .leftMouseDown ? 1 : 0) {
                    if type == .leftMouseDown { wv.mouseDown(with: e) } else { wv.mouseUp(with: e) }
                }
            }
            then()
        }
    }

    private func shoot(suffix: String, then: @escaping () -> Void) {
        let base = output.deletingPathExtension().path
        let url = URL(fileURLWithPath: base + suffix + ".png")
        SelfTest.writeWindowPNG(of: controller, to: url) { error in
            if let error { print("popup-test: screenshot failed \(error)") } else { print("popup-test: wrote \(url.path)") }
            then()
        }
    }

    private func load(_ url: URL, in tab: Tab?, then: @escaping () -> Void) {
        guard let tab else { return finish() }
        var done = false
        controller.onFinishLoad = { [weak self] loaded in
            guard !done, loaded === tab else { return }
            done = true
            self?.controller.onFinishLoad = nil
            self?.after(0.3, then)
        }
        tab.load(url)
    }

    private func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }
}
