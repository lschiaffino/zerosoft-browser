import AppKit
import BrowserCore
import WebKit

/// `ZeroBrowser --pip-test out.png http://127.0.0.1:PORT/index.html`
/// (serve Tests/PipPages). A player's Picture in Picture button works (the
/// SPI is on); a page can't open the floating window without a click;
/// View ▸ Picture in Picture leaves, enters with the playing video (not the
/// small preview), and with nothing playing takes the largest one; it
/// respects a site's `disablepictureinpicture`; a paused background tab in
/// Picture in Picture is never put to sleep (the sleep probe lets it go
/// otherwise); closing its tab, or its window, closes the floating window. Writes out.png (the browser window while the
/// video floats: the page shows WebKit's placeholder). Prints PASS/FAIL per
/// check, exits 0 only if all pass.
///
/// The floating window belongs to macOS's "Picture in Picture" process (the
/// app's own PIPPanel is only a proxy that stays "visible" after it closes),
/// so checks read the window server's list: owner and layer, never content.
/// Its picture can't be captured without Screen Recording permission.
final class PipTest {
    let controller: BrowserWindowController
    let output: URL
    let page: URL
    private var failures = 0

    init(controller: BrowserWindowController, output: URL, page: URL) {
        self.controller = controller
        self.output = output
        self.page = page
    }

    private func check(_ ok: Bool, _ name: String) {
        print("pip-test: \(ok ? "PASS" : "FAIL") \(name)")
        if !ok { failures += 1 }
    }

    private var wv: WKWebView? { controller.current?.liveWebView }
    private var lockedURL: URL { page.deletingLastPathComponent().appendingPathComponent("locked.html") }
    private var menuItem: NSMenuItem {
        NSMenuItem(title: "Picture in Picture", action: #selector(BrowserWindowController.togglePictureInPicture(_:)), keyEquivalent: "")
    }

    /// A floating (layer > 0) window of macOS's Picture in Picture process is on screen.
    static var floatingVideoOnScreen: Bool {
        guard let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return false }
        return all.contains { info in
            (info[kCGWindowOwnerName as String] as? String) == "Picture in Picture"
                && ((info[kCGWindowLayer as String] as? Int) ?? 0) > 0
        }
    }

    func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        DispatchQueue.main.asyncAfter(deadline: .now() + 150) { [weak self] in
            print("pip-test: FAIL timed out (full screen state \(self?.wv?.fullscreenState.rawValue ?? -1), floating \(Self.floatingVideoOnScreen))")
            self?.failures += 1; self?.finish()
        }
        waitLoad { [self] in after(1.0) { [self] in start() } }
        controller.open(page, typed: true)
    }

    /// Page-world script WITHOUT a user gesture (WebKit SPI), so the test's
    /// own reads never hand the page a click; evaluateJavaScript would.
    private func js(_ code: String, _ then: @escaping (String) -> Void) {
        let sel = NSSelectorFromString("_evaluateJavaScriptWithoutUserGesture:completionHandler:")
        guard let wv, wv.responds(to: sel) else { check(false, "no-gesture script SPI"); return then("nil") }
        typealias Eval = @convention(c) (AnyObject, Selector, NSString, @escaping @convention(block) (Any?, Error?) -> Void) -> Void
        unsafeBitCast(wv.method(for: sel), to: Eval.self)(wv, sel, code as NSString) { v, _ in
            then(v as? String ?? "\(v ?? "nil")")
        }
    }

    /// The menu item, as the user chooses it.
    private func menu(_ then: @escaping (PictureInPicture.Outcome) -> Void) {
        controller.onPictureInPictureForTest = { [weak self] outcome in
            self?.controller.onPictureInPictureForTest = nil
            self?.after(0.8) { then(outcome) }
        }
        controller.togglePictureInPicture(nil)
    }

    private func pipElement(_ then: @escaping (String) -> Void) {
        js("document.pictureInPictureElement ? document.pictureInPictureElement.id : 'none'", then)
    }

    /// The sleep check's page probe (the one `Tab.suspend` runs, in the
    /// isolated world): true keeps the tab awake.
    private func keepsAwake(_ tab: Tab, _ then: @escaping (Bool?) -> Void) {
        guard let wv = tab.liveWebView else { return then(nil) }
        wv.evaluateJavaScript(Tab.keepsAwakeJS, in: nil, in: Tab.agentWorld) { r in then((try? r.get()) as? Bool) }
    }

    /// Negative control first: out of Picture in Picture, the sleep probe
    /// lets the tab go (so the later "isn't put to sleep" is its doing).
    private func start() {
        guard let tab1 = controller.current else { check(false, "page loaded"); return finish() }
        check(!Self.floatingVideoOnScreen, "no floating video to begin with")
        check(Tab.canPictureInPicture, "WebKit offers what Picture in Picture needs here")
        check(tab1.liveWebView.map(Tab.isPictureInPictureActive) == false, "WebKit's flag: no Picture in Picture yet")
        keepsAwake(tab1) { [self] awake in
            check(awake == false, "out of Picture in Picture, the sleep probe lets the tab sleep (\(awake.map(String.init) ?? "nil"))")
            step1(tab1)
        }
    }

    private func step1(_ tab1: Tab) {
        js("JSON.stringify([document.pictureInPictureEnabled, v.webkitSupportsPresentationMode('picture-in-picture'), log])") { [self] s in
            check(s.hasPrefix("[true,true,"), "the page's videos can do Picture in Picture (got \(s))")
            check(s.contains("unprompted:NotAllowedError"), "a page can't open Picture in Picture by itself, without a click")
            check(!Self.floatingVideoOnScreen, "and no floating window opened")
            check(controller.validateMenuItem(menuItem), "View ▸ Picture in Picture is offered on a page")
            // As a click on the player's own button.
            wv?.callAsyncJavaScript("await v.requestPictureInPicture(); return 'ok'", arguments: [:], in: nil, in: .page) { [self] r in
                check((try? r.get()) as? String == "ok", "the player's Picture in Picture button works")
                waitFor({ Self.floatingVideoOnScreen }) { [self] ok in
                    check(ok, "a floating video window is on screen, above other windows")
                    after(1.5) { [self] in
                        shot()
                        // That click's activation runs out before the page starts hunting for another.
                        after(5.0) { [self] in step1Leave(tab1) }
                    }
                }
            }
        }
    }

    /// The page hunts for a "click" (activation, pop-up, full screen) while
    /// the menu's no-gesture script brings its video back.
    private func step1Leave(_ tab1: Tab) {
        js("log.length = 0; hammer(); navigator.userActivation.isActive ? 'active' : 'idle'") { [self] before in
            check(before == "idle", "the page has no activation before the menu (\(before))")
            guard let w = wv else { check(false, "web view"); return finish() }
            // The call the menu lists videos with (and leaves with), alone.
            Tab.callWithoutUserGesture(w, "return 1", [:]) { [self] _ in
                after(1.5) { [self] in
                    js("JSON.stringify(log)") { [self] log in
                        check(!log.contains("activation:") && !log.contains("opened") && !log.contains("entered"),
                              "the menu's script hands the page no click (no activation, pop-up or full screen: \(log))")
                        step1Menu(tab1)
                    }
                }
            }
        }
    }

    /// Back from Picture in Picture, WebKit gives the page an activation of
    /// its own (as when the floating window's button is used; the page's own
    /// exitPictureInPicture() gets it too): pop-ups stay refused. Not hammered
    /// here: full screen, which a page asking mid-return leaves WebKit stuck
    /// "exiting" in its own tab (a WebKit race; the page's own exit does it too).
    private func step1Menu(_ tab1: Tab) {
        js("log.length = 0; hammer(true); 'ok'") { [self] _ in
            menu { [self] outcome in
                check(outcome == .left, "View ▸ Picture in Picture brings it back (\(outcome))")
                after(2.5) { [self] in
                    js("JSON.stringify(log)") { [self] log in
                        check(!log.contains("opened") && controller.tabs.count == 1,
                              "while it comes back, the page gets no pop-up (\(log))")
                        waitFor({ !Self.floatingVideoOnScreen }) { [self] ok in
                            check(ok, "and the floating window closes")
                            pipElement { [self] id in
                                check(id == "none", "the video is back in the page")
                                step2(tab1)
                            }
                        }
                    }
                }
            }
        }
    }

    private func step2(_ tab1: Tab) {
        let tabCount = controller.tabs.count
        // Pop-ups only: a full screen request racing the floating window's
        // opening leaves WebKit stuck (see step1Menu), as with the page's own button.
        js("v.play(); window.tryPopup = true; log.length = 0; hammer(true); 'ok'") { [self] _ in
            after(0.5) { [self] in
                menu { [self] outcome in
                    check(outcome == .entered, "View ▸ Picture in Picture enters (\(outcome))")
                    after(1.5) { [self] in
                        js("window.tryPopup = false; JSON.stringify(log)") { [self] log in
                            print("pip-test: page log while entering: \(log)")
                            // The attack was live: the page had an activation to spend.
                            check(log.contains("activation:"), "the hostile page had an activation while the menu entered (so the next check means something)")
                            check(controller.tabs.count == tabCount && !log.contains("opened"),
                                  "the page can't spend it on a pop-up (timer or enter event)")
                        }
                        pipElement { [self] id in
                            check(id == "v", "with the playing video, not the bigger paused preview (got \(id))")
                            waitFor({ Self.floatingVideoOnScreen }) { [self] ok in
                                check(ok, "in a floating window")
                                // Paused: only Picture in Picture keeps the tab from sleeping.
                                js("v.pause(); 'ok'") { [self] _ in
                                    waitLoad { [self] in after(1.0) { [self] in step3(tab1) } }
                                    controller.addTab(url: lockedURL)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func step3(_ tab1: Tab) {
        check(controller.current !== tab1, "another tab is in front")
        tab1.liveWebView?.requestMediaPlaybackState { [self] state in
            check(state == .paused, "the tab's video is paused, so only Picture in Picture can keep it awake (state \(state.rawValue))")
        }
        keepsAwake(tab1) { [self] awake in
            check(awake == true, "in Picture in Picture, the sleep probe keeps the tab awake")
        }
        tab1.suspend(canSleep: { true }) { [self] slept in
            check(!slept && tab1.liveWebView != nil, "a paused background tab in Picture in Picture isn't put to sleep")
            check(Self.floatingVideoOnScreen, "and its floating window stays")
            check(controller.validateMenuItem(menuItem), "the menu is offered on the other tab")
            menu { [self] outcome in
                check(outcome == .noVideo, "on a site that turned it off, the menu does nothing (\(outcome))")
                pipElement { [self] id in
                    check(id == "none", "and the site's video stays in the page")
                    step4(tab1)
                }
            }
        }
    }

    private func step4(_ tab1: Tab) {
        controller.select(tab1)
        after(0.5) { [self] in
            menu { [self] outcome in
                check(outcome == .left, "back on the tab, the menu brings the video back (\(outcome))")
                js("v.pause(); 'ok'") { [self] _ in
                    after(0.5) { [self] in
                        menu { [self] outcome in
                            pipElement { [self] id in
                                check(outcome == .entered && id == "preview", "with nothing playing, the menu takes the largest video on screen (\(outcome), \(id))")
                                // Closing the tab closes its floating window.
                                controller.closeTab(nil)
                                waitFor({ !Self.floatingVideoOnScreen }) { [self] ok in
                                    check(ok, "closing the tab closes its floating window")
                                    step5()
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    /// Closing a whole window closes its tabs' floating windows too.
    private func step5() {
        let w2 = BrowserWindowController(initialURL: nil)
        (NSApp.delegate as? AppDelegate)?.windows.append(w2)
        w2.showWindow(nil)
        var done = false
        w2.onFinishLoad = { [self, weak w2] _ in
            guard let w2, !done else { return }
            done = true
            w2.onFinishLoad = nil
            after(1.5) { [self] in
                w2.current?.liveWebView?.callAsyncJavaScript("await v.requestPictureInPicture(); return 'ok'", arguments: [:], in: nil, in: .page) { [self] r in
                    waitFor({ Self.floatingVideoOnScreen }) { [self] ok in
                        check(ok && (try? r.get()) != nil, "in a second window, the player's button works")
                        w2.window?.close()
                        waitFor({ !Self.floatingVideoOnScreen }) { [self] ok in
                            check(ok, "closing the window closes its floating window")
                            finish()
                        }
                    }
                }
            }
        }
        w2.open(page, typed: true)
    }

    /// The browser window while the video floats (WebKit's placeholder in
    /// the page). Only this app's window is captured.
    private func shot() {
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let w = controller.window,
              let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return }
        let capture = unsafeBitCast(sym, to: Capture.self)
        // kCGWindowListOptionIncludingWindow, kCGWindowImageBoundsIgnoreFraming
        guard let img = capture(.null, 1 << 3, UInt32(w.windowNumber), 1 << 0)?.takeRetainedValue(),
              let png = NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:]),
              (try? png.write(to: output)) != nil else { return print("pip-test: no screenshot") }
        print("pip-test: wrote \(output.path)")
    }

    private func waitFor(_ cond: @escaping () -> Bool, tries: Int = 50, _ then: @escaping (Bool) -> Void) {
        if cond() { return after(0.3) { then(true) } }
        if tries == 0 { return then(false) }
        after(0.1) { [self] in waitFor(cond, tries: tries - 1, then) }
    }

    private func finish() {
        print("pip-test: \(failures == 0 ? "ALL PASS" : "\(failures) FAILED")")
        let code: Int32 = failures == 0 ? 0 : 1
        DispatchQueue.main.async { exit(code) }
    }

    private func waitLoad(_ then: @escaping () -> Void) {
        var done = false
        controller.onFinishLoad = { [weak self] _ in
            guard !done else { return }
            done = true
            self?.controller.onFinishLoad = nil
            self?.after(0.5, then)
        }
    }

    private func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }
}
