import AppKit
import BrowserCore
import WebKit

/// `ZeroBrowser --autoplay-test out.png http://127.0.0.1:PORT/index.html`
/// (serve Tests/AutoplayPages). The page starts two players by itself, one
/// with sound and one muted, and checks:
/// - by default (Stop Media with Sound) only the muted one plays; the page's
///   own play() without a click is refused, and a click on Play works;
/// - Site Info shows the Auto-Play menu with the site's choice; choosing
///   does not reload the page, and the site's next load follows it;
/// - Allow All Auto-Play lets the sound start; Never Auto-Play stops even
///   the muted one; another site (localhost on the same port) keeps the
///   default; choosing Stop Media with Sound again forgets the site;
/// - a redirect to another site follows the site it lands on, both ways;
/// - the menu sets the site Site Info opened for, even after the tab moved on;
/// - a private window starts with the same choice, keeps its own, and its
///   page plays as its own choice says;
/// - Settings ▸ General ▸ Auto-Play sets what sites without a choice get,
///   and a site's own choice still wins.
/// Prints PASS/FAIL per check, exits 0 only if all pass.
final class AutoplayTest {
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
        print("autoplay-test: \(ok ? "PASS" : "FAIL") \(name)")
        if !ok { failures += 1 }
    }

    func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) { [weak self] in
            print("autoplay-test: FAIL timed out"); self?.failures += 1; self?.finish()
        }
        check(BrowserWindowController.canSetAutoplay, "WebKit has the per-page Auto-Play call")
        check(controller.current?.liveWebView?.configuration.mediaTypesRequiringUserActionForPlayback == .audio,
              "web views require a click for media with sound")
        load(TestPages.fresh(page)) { [self] in byDefault() }
    }

    private func byDefault() {
        state { [self] s in
            check(s == "paused,playing", "default: the player with sound waits, the muted one plays (\(s))")
            js("tryPlay()") { [self] _ in
                after(0.6) { [self] in
                    js("lastTry") { [self] r in
                        check(r == "error: NotAllowedError", "the page's own play() without a click is refused (\(r))")
                        js("unmuteSilent()") { [self] _ in
                            after(0.8) { [self] in
                                state { [self] s in
                                    check(s == "paused,paused",
                                          "a page unmuting its player without a click doesn't get sound (\(s))")
                                    click()
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    /// Play, as a click on the page (callAsyncJavaScript counts as one).
    private func click() {
        let tab = controller.current
        tab?.liveWebView?.callAsyncJavaScript("return await playSound()", in: nil, in: .page) { [self] r in
            check((try? r.get()) as? String == "playing", "a click on Play plays it (\((try? r.get()) ?? "error"))")
            waitFor({ tab?.audio.isPlaying == true }, "WebKit reports the sound") { [self] in
                js("stopAll()") { [self] _ in siteInfo() }
            }
        }
    }

    private func popUp() -> AutoplayPopUp? {
        guard let view = controller.siteInfoForCapture?.0 else { return nil }
        func find(_ v: NSView) -> AutoplayPopUp? {
            if let p = v as? AutoplayPopUp { return p }
            for s in v.subviews { if let p = find(s) { return p } }
            return nil
        }
        return find(view)
    }

    private func openSiteInfo(_ then: @escaping (AutoplayPopUp?) -> Void) {
        controller.showSiteInfo(nil)
        after(0.5) { [self] in then(popUp()) }
    }

    private func siteInfo() {
        openSiteInfo { [self] p in
            check(p != nil, "Site Info shows the Auto-Play menu")
            check(p?.itemTitles == ["Allow All Auto-Play", "Stop Media with Sound", "Never Auto-Play"], "with Safari's three choices")
            check(p?.titleOfSelectedItem == "Stop Media with Sound", "the site's choice: Stop Media with Sound (\(p?.titleOfSelectedItem ?? "-"))")
            shoot(suffix: "-siteinfo") { [self] in
                let before = controller.current?.liveWebView?.backForwardList.currentItem
                p?.choose(.allowAll)
                after(0.8) { [self] in
                    check(controller.exceptions.autoplay.policy(forPage: page) == .allowAll, "Allow All Auto-Play is kept for the site")
                    check(controller.current?.liveWebView?.backForwardList.currentItem === before && controller.current?.liveWebView?.isLoading == false,
                          "choosing doesn't reload the page")
                    state { [self] s in
                        check(s == "paused,paused", "and the page on screen is left as it is (\(s))")
                        controller.siteInfoPopoverClose()
                        load(TestPages.fresh(page)) { [self] in allowed() }
                    }
                }
            }
        }
    }

    private func allowed() {
        let tab = controller.current
        state { [self] s in
            check(s == "playing,playing", "Allow All Auto-Play: the player with sound starts by itself (\(s))")
            waitFor({ tab?.audio.isPlaying == true }, "WebKit reports the sound") { [self] in
                js("stopAll()") { [self] _ in redirects() }
            }
        }
    }

    /// `/redirect?host=…&to=…` on the test server: a 302 to the other
    /// loopback name, i.e. another site. The site the load ends on decides.
    private func redirect(from host: String, to other: String) -> URL {
        var c = URLComponents(url: page, resolvingAgainstBaseURL: false)!
        c.host = host
        c.path = "/redirect"
        c.queryItems = [URLQueryItem(name: "host", value: other),
                        URLQueryItem(name: "to", value: "/index.html?run=\(UUID().uuidString)")]
        return c.url!
    }

    private func redirects() {
        load(redirect(from: "127.0.0.1", to: "localhost")) { [self] in
            state { [self] s in
                check(controller.current?.committedURL?.host == "localhost", "a redirect from the allowed site lands on localhost")
                check(s == "paused,playing", "and the site it lands on decides: no sound (\(s))")
                load(redirect(from: "localhost", to: "127.0.0.1")) { [self] in
                    state { [self] s in
                        check(controller.current?.committedURL?.host == "127.0.0.1", "a redirect to the allowed site lands on it")
                        check(s == "playing,playing", "and plays as that site allows (\(s))")
                        js("stopAll()") { [self] _ in pinnedSite() }
                    }
                }
            }
        }
    }

    /// The menu sets the site Site Info opened for, even if the tab has
    /// moved on to another site before the user picks.
    private func pinnedSite() {
        openSiteInfo { [self] p in
            check(p?.titleOfSelectedItem == "Allow All Auto-Play", "Site Info shows the site's choice (\(p?.titleOfSelectedItem ?? "-"))")
            guard var c = URLComponents(url: page, resolvingAgainstBaseURL: false) else { return finish() }
            c.host = "localhost"
            controller.open(TestPages.fresh(c.url ?? page), typed: true)
            after(1.0) { [self] in
                p?.choose(.never)
                check(controller.exceptions.autoplay.policy(forPage: page) == .never, "a choice made after the tab moved on goes to the site Site Info named")
                check(!controller.exceptions.autoplay.hasChoice(forPage: c.url), "not to the site the tab is on now")
                controller.siteInfoPopoverClose()
                load(TestPages.fresh(page)) { [self] in never() }
            }
        }
    }

    private func never() {
        state { [self] s in
            check(s == "paused,paused", "Never Auto-Play: not even the muted player starts (\(s))")
            js("tryPlay()") { [self] _ in
                after(0.6) { [self] in
                    js("lastTry") { [self] r in
                        check(r == "error: NotAllowedError", "and the page's own play() is refused (\(r))")
                        otherSite()
                    }
                }
            }
        }
    }

    /// localhost on the same port is another site: the default applies.
    private func otherSite() {
        guard var c = URLComponents(url: page, resolvingAgainstBaseURL: false) else { return finish() }
        c.host = "localhost"
        let other = c.url ?? page
        load(TestPages.fresh(other)) { [self] in
            state { [self] s in
                check(s == "paused,playing", "another site keeps Stop Media with Sound (\(s))")
                privateWindow()
            }
        }
    }

    private func privateWindow() {
        let pw = BrowserWindowController(initialURL: nil, mode: .private)
        (NSApp.delegate as? AppDelegate)?.show(pw)
        check(pw.exceptions.autoplay.policy(forPage: page) == .never, "a private window starts with the site's choice")
        pw.exceptions.autoplay.set(.allowAll, forPage: page)
        check(controller.exceptions.autoplay.policy(forPage: page) == .never, "and its own change stays there")
        var done = false
        pw.onFinishLoad = { [weak self, weak pw] _ in
            guard !done, let self, let pw else { return }
            done = true
            pw.onFinishLoad = nil
            self.state(in: pw.current?.liveWebView) { [self] s in
                self.check(s == "playing,playing", "the private window's page plays as its own choice says (\(s))")
                pw.current?.liveWebView?.evaluateJavaScript("stopAll()")
                pw.window?.close()
                self.after(0.5) { self.back() }
            }
        }
        pw.open(TestPages.fresh(page), typed: true)
    }

    private func back() {
        load(TestPages.fresh(page)) { [self] in
            openSiteInfo { [self] p in
                p?.choose(.stopWithSound)
                check(!controller.exceptions.autoplay.hasChoice(forPage: page), "Stop Media with Sound forgets the site")
                controller.siteInfoPopoverClose()
                js("stopAll()") { [self] _ in
                    load(TestPages.fresh(page)) { [self] in
                        state { [self] s in
                            check(s == "paused,playing", "and the default is back (\(s))")
                            shoot(suffix: "") { [self] in settingsDefault() }
                        }
                    }
                }
            }
        }
    }

    /// Settings ▸ General ▸ Auto-Play: what sites without their own choice get.
    private func settingsDefault() {
        let settings = SettingsWindowController.shared
        settings.showWindow(nil)
        let g = settings.general
        _ = g.view
        g.refresh()
        check(g.autoplay.itemTitles == AutoplayPolicy.allCases.map(\.title), "Settings ▸ General has the Auto-Play menu")
        check(g.autoplay.titleOfSelectedItem == "Stop Media with Sound", "set to Stop Media with Sound (\(g.autoplay.titleOfSelectedItem ?? "-"))")
        check(g.advanced.isHidden, "in the main part, not behind Advanced")
        check(g.autoplay.isEnabled, "and it can be changed (WebKit has the per-page call)")
        g.autoplay.selectItem(withTag: AutoplayPolicy.never.rawValue)
        g.chooseAutoplay(g.autoplay)
        check(BrowserSettings.autoplayDefault(in: AppSettings.defaults) == .never, "choosing Never Auto-Play stores it")
        after(0.5) { [self] in
            if let w = settings.window {
                let url = URL(fileURLWithPath: output.deletingPathExtension().path + "-settings.png")
                print(WindowShot.write(w, to: url) ? "autoplay-test: wrote \(url.path)" : "autoplay-test: settings screenshot failed")
            }
            settings.window?.orderOut(nil)
            guard var c = URLComponents(url: page, resolvingAgainstBaseURL: false) else { return finish() }
            c.host = "localhost"
            let other = c.url ?? page
            load(TestPages.fresh(other)) { [self] in
                state { [self] s in
                    check(s == "paused,paused", "a site without its own choice follows the setting: Never (\(s))")
                    openSiteInfo { [self] p in
                        check(p?.titleOfSelectedItem == "Never Auto-Play", "Site Info shows what the site gets (\(p?.titleOfSelectedItem ?? "-"))")
                        p?.choose(.stopWithSound)
                        check(controller.exceptions.autoplay.hasChoice(forPage: other), "Stop Media with Sound under a Never default is kept as the site's own")
                        controller.siteInfoPopoverClose()
                        load(TestPages.fresh(other)) { [self] in
                            state { [self] s in
                                check(s == "paused,playing", "and the site plays its muted video again (\(s))")
                                load(TestPages.fresh(page)) { [self] in
                                    state { [self] s in
                                        check(s == "paused,paused", "127.0.0.1, without a choice now, follows Never (\(s))")
                                        BrowserSettings.setAutoplayDefault(.default, in: AppSettings.defaults)
                                        finish()
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func finish() {
        print("autoplay-test: \(failures == 0 ? "ALL PASS" : "\(failures) FAILED")")
        for t in controller.tabs { t.liveWebView?.evaluateJavaScript("stopAll && stopAll()") }
        let code: Int32 = failures == 0 ? 0 : 1
        DispatchQueue.main.async { exit(code) }
    }

    // MARK: Helpers

    /// Waits a moment for autoplay to settle, then reads the players.
    private func state(in webView: WKWebView? = nil, _ then: @escaping (String) -> Void) {
        after(0.8) { [self] in js("state()", in: webView, then) }
    }

    /// Page-world script WITHOUT a user gesture (WebKit SPI), so the
    /// test's reads never count as a click; evaluateJavaScript would.
    private func js(_ code: String, in webView: WKWebView? = nil, _ then: @escaping (String) -> Void) {
        let sel = NSSelectorFromString("_evaluateJavaScriptWithoutUserGesture:completionHandler:")
        guard let wv = webView ?? controller.current?.liveWebView, wv.responds(to: sel) else { check(false, "no-gesture script SPI"); return then("nil") }
        typealias Eval = @convention(c) (AnyObject, Selector, NSString, @escaping @convention(block) (Any?, Error?) -> Void) -> Void
        unsafeBitCast(wv.method(for: sel), to: Eval.self)(wv, sel, code as NSString) { v, _ in
            then(v as? String ?? "\(v ?? "nil")")
        }
    }

    private func shoot(suffix: String, then: @escaping () -> Void) {
        let base = output.deletingPathExtension().path
        let url = URL(fileURLWithPath: base + suffix + ".png")
        SelfTest.writeWindowPNG(of: controller, to: url) { error in
            if let error { print("autoplay-test: screenshot failed \(error)") } else { print("autoplay-test: wrote \(url.path)") }
            then()
        }
    }

    private func waitFor(_ cond: @escaping () -> Bool, _ name: String, tries: Int = 40, _ then: @escaping () -> Void) {
        if cond() { return then() }
        if tries == 0 { check(false, "\(name) within 4 s"); return then() }
        after(0.1) { [self] in waitFor(cond, name, tries: tries - 1, then) }
    }

    private func load(_ url: URL, then: @escaping () -> Void) {
        var done = false
        controller.onFinishLoad = { [weak self] _ in
            guard !done else { return }
            done = true
            self?.controller.onFinishLoad = nil
            self?.after(0.3, then)
        }
        controller.open(url, typed: true)
    }

    private func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }
}
