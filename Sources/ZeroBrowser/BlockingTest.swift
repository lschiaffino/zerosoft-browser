import AppKit
import BrowserCore
import Network
import WebKit

/// `ZeroBrowser --blocking-test out.png http://127.0.0.1:PORT/index.html`
/// (serve Tests/BlockingPages; `localhost` must reach the same server).
///
/// The rules get one test rule that blocks `http://localhost:*/tracker.js`.
/// The page (on 127.0.0.1 or localhost) asks for it as a script and as an
/// image, and embeds a frame from the other host that asks for it too.
/// Checks: the rules stop all three and Site Info counts them; "Turn Off
/// Blocking for This Site" reloads and lets the page's (and its frame's)
/// loads through; another site stays blocked, and so does the excepted site
/// when embedded in it; while a page that isn't excepted navigates to an
/// excepted site (a server that never answers), it stays blocked; back to the site, and a new tab on it, stay
/// unblocked; a private window starts blocked and its own exception never
/// reaches normal windows; "Turn On Blocking" blocks again; the start page
/// offers nothing. Prints PASS/FAIL per check, exits 0 only if all pass.
final class BlockingTest {
    static let rule: [String: Any] = [
        "trigger": ["url-filter": "^http://localhost:[0-9]+/tracker\\.js"],
        "action": ["type": "block"],
    ]

    let controller: BrowserWindowController
    let output: URL
    let page: URL
    private var failures = 0
    private var app: AppDelegate? { NSApp.delegate as? AppDelegate }
    /// A loopback server that accepts and never answers: a navigation to it
    /// stays provisional.
    private var hangListener: NWListener?
    private var held: [NWConnection] = []

    init(controller: BrowserWindowController, output: URL, page: URL) {
        self.controller = controller
        self.output = output
        self.page = page
    }

    private func check(_ ok: Bool, _ name: String) {
        print("blocking-test: \(ok ? "PASS" : "FAIL") \(name)")
        if !ok { failures += 1 }
    }

    /// The test page on `host` (same port, a fresh run query).
    private func url(_ host: String) -> URL {
        var c = URLComponents(url: TestPages.fresh(page), resolvingAgainstBaseURL: false)
        c?.host = host
        return c?.url ?? page
    }

    private var site127: String { "127.0.0.1:\(page.port ?? 80)" }
    private var siteLocal: String { "localhost:\(page.port ?? 80)" }

    func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) { [weak self] in
            print("blocking-test: FAIL timed out"); self?.failures += 1; self?.finish()
        }
        // The test store is fresh: EasyPrivacy and EasyList are converted and compiled
        // first, as on a first launch: the start page shows meanwhile, web pages wait.
        startPageFirst(started: Date())
    }

    /// While the rules compile: the start page is up (saying so), and a
    /// link clicked on it in a second tab is held, then loads blocked once
    /// they're in; the first tab's start page then gives the rule count.
    private func startPageFirst(started: Date, tries: Int = 100) {
        guard let first = controller.current, let wv = first.liveWebView else { check(false, "a start page tab"); return finish() }
        wv.evaluateJavaScript("[document.URL, document.readyState, (document.getElementById('\(StartPage.rulesID)') || {}).textContent || '']") { [self] v, _ in
            let r = v as? [String]
            let shown = r?.first == "about:blank" && r?[1] == "complete" && r?.last?.hasPrefix("Tracker and ad blocking: preparing") == true
            if !shown, !ContentBlocker.shared.isReady, tries > 0 { return after(0.05) { [self] in startPageFirst(started: started, tries: tries - 1) } }
            let ms = Int(Date().timeIntervalSince(started) * 1000)
            check(shown && !ContentBlocker.shared.isReady, "the start page shows while the rules compile (\(ms) ms in): \(r?.last ?? "nil")")
            shoot("-preparing") { [self] in
            let gate = controller.addTab(url: nil)
            after(0.5) { [self] in
                let link = String(data: (try? JSONSerialization.data(withJSONObject: [url("127.0.0.1").absoluteString])) ?? Data(), encoding: .utf8) ?? "[]"
                load(controller, nil, trigger: {
                    gate.liveWebView?.evaluateJavaScript("location.href = \(link)[0]")
                }) { [self] in
                    print("blocking-test: rules in and the link's page loaded \(Int(Date().timeIntervalSince(started) * 1000)) ms in")
                    check(controller.current === gate && gate.committedURL?.host == "localhost", "the newest held link loads once the rules are in, not the one before it: \(gate.committedURL?.absoluteString ?? "nil")")
                    state(controller) { [self] loaded, frame in
                        check(loaded == false && frame == false, "and its trackers are blocked (loaded \(String(describing: loaded)), frame \(String(describing: frame)))")
                        wv.evaluateJavaScript("document.getElementById('\(StartPage.rulesID)').textContent") { [self] text, _ in
                            let t = text as? String ?? "nil"
                            check(t == StartPage.rulesText(ContentBlocker.shared.totalRuleCount), "the first tab's start page now gives the rule count: \(t)")
                            controller.closeTab(nil)
                            check(controller.current === first, "back on the first tab's start page")
                            after(0.5) { [self] in start() }
                        }
                    }
                }
                after(0.5) { [self] in
                    guard !ContentBlocker.shared.isReady else { return check(false, "the rules compiled before the link could be checked") }
                    check(gate.committedURL == nil || gate.committedURL?.scheme == "about", "a link clicked on a start page waits for the rules: \(gate.committedURL?.absoluteString ?? "nothing committed")")
                    check(gate.liveWebView?.url?.host != "127.0.0.1", "nothing of the page loaded yet: \(gate.liveWebView?.url?.absoluteString ?? "nil")")
                    // A second link while the first waits: only the newest goes ahead.
                    let second = String(data: (try? JSONSerialization.data(withJSONObject: [url("localhost").absoluteString])) ?? Data(), encoding: .utf8) ?? "[]"
                    gate.liveWebView?.evaluateJavaScript("location.href = \(second)[0]")
                }
            }
            }
        }
    }

    private func start() {
        check(ContentBlocker.shared.ruleList != nil, "the rules compiled (\(ContentBlocker.shared.ruleCount) with the test rule)")
        let ep = ContentBlocker.shared.filterInfo["easyprivacy"]
        let el = ContentBlocker.shared.filterInfo["easylist"]
        check(ContentBlocker.shared.filterRuleLists.count == 4 && (ep?.rules ?? 0) > 40_000,
              "EasyPrivacy compiled: \(ep?.rules ?? 0) rules, \(ep?.skipped.map(String.init) ?? "cached") skipped")
        check((el?.rules ?? 0) > 40_000,
              "EasyList compiled: \(el?.rules ?? 0) rules, \(el?.skipped.map(String.init) ?? "cached") skipped")
        check(controller.blockingInfo(for: controller.current!) == nil, "the start page offers no blocking row")
        check(controller.shieldLabel.stringValue.isEmpty, "no toolbar shield on the start page: \(controller.shieldLabel.stringValue)")
        load(controller, url("127.0.0.1")) { [self] in blocked() }
    }

    private func blocked() {
        let tab = controller.current!
        state(controller) { [self] loaded, frame in
            check(loaded == false, "the page's tracker script is blocked")
            check(frame == false, "the frame's tracker is blocked too")
            check(tab.blockedOnPage >= 5, "WebKit reported the blocked loads: \(tab.blockedOnPage) (script, image, frame's script, user:pw@ script and image)")
            check(!tab.blockingOff, "the rules are in the tab's web view")
            filterLists { [self] ep, el in
            check(ep == false, "EasyPrivacy blocks the page's own /adobe-analytics.js")
            check(el == false, "EasyList blocks the page's own /jquery.popunder.js")
            credentials { [self] cred, cred3p in
            check(cred == false, "a script and an image whose addresses carry a user name are blocked")
            check(cred3p == false, "and one from another site")
            popover { [self] summary, button in
                check(summary?.hasSuffix("trackers and ads blocked on this page.") == true, "Site Info counts them: \(summary ?? "nil")")
                check(button?.title == "Turn Off Blocking for This Site", "Site Info offers Turn Off: \(button?.title ?? "nil")")
                check(controller.shieldLabel.stringValue == "shield \(tab.blockedOnPage)", "the toolbar shield shows the count: \(controller.shieldLabel.stringValue)")
                shootPopover("-on") { [self] in
                    load(controller, nil, trigger: { button?.performClick(nil) }) { [self] in turnedOff(tab) }
                }
            }
            }
            }
        }
    }

    /// Whether the page's `/adobe-analytics.js` (an EasyPrivacy filter) and
    /// `/jquery.popunder.js` (an EasyList filter) ran.
    private func filterLists(_ then: @escaping (Bool?, Bool?) -> Void) {
        guard let wv = controller.current?.liveWebView else { return then(nil, nil) }
        wv.evaluateJavaScript("[window.easyPrivacyLoaded === true, window.easyListLoaded === true]") { v, _ in
            let both = v as? [Bool]
            then(both?.first, both?.last)
        }
    }

    /// Whether the page's `http://user:pw@<host>/cred.js` ran and its
    /// `http://user@<host>/cred.svg` image loaded: true or false when both
    /// agree, nil otherwise (waits for the image).
    private func credentials(tries: Int = 30, _ then: @escaping (Bool?, Bool?) -> Void) {
        guard let wv = controller.current?.liveWebView else { return then(nil, nil) }
        wv.evaluateJavaScript("[window.credLoaded, window.credImage, window.cred3pLoaded]") { [self] v, _ in
            let r = v as? [Any]
            let script = r?.first as? Bool, image = r?[1] as? Bool, third = r?.last as? Bool
            if image == nil, tries > 0 { return after(0.1) { [self] in credentials(tries: tries - 1, then) } }
            then(script != nil && script == image ? script : nil, third)
        }
    }

    /// A page can't give itself a user name to make the rule stand aside:
    /// `history.pushState` to a `user:pw@` form of its own address either
    /// throws (the HTML spec forbids changing them) or, if it went through,
    /// the credentialed script it then adds must still be blocked.
    private func pushedCredentials() {
        load(controller, url("127.0.0.1")) { [self] in
            guard let wv = controller.current?.liveWebView else { check(false, "a tab in front"); return finish() }
            let js = """
            window.pushedCred = "pending"; window.credLoaded = false;
            try { history.pushState(null, "", "http://user:pw@" + location.host + location.pathname); window.pushThrew = false; }
            catch (e) { window.pushThrew = true; }
            const s = document.createElement("script");
            s.src = "http://user:pw@" + location.host + "/cred.js?pushed" + Math.random();
            s.onload = () => { window.pushedCred = window.credLoaded; };
            s.onerror = () => { window.pushedCred = false; };
            document.head.appendChild(s);
            """
            wv.evaluateJavaScript(js) { [self] _, _ in poll(wv, tries: 30) }
        }
    }

    private func poll(_ wv: WKWebView, tries: Int) {
        wv.evaluateJavaScript("[window.pushedCred, window.pushThrew, location.href]") { [self] v, _ in
            let r = v as? [Any]
            if (r?.first as? String) == "pending", tries > 0 { return after(0.1) { [self] in poll(wv, tries: tries - 1) } }
            let href = r?.last as? String ?? "?"
            check((r?.first as? Bool) == false,
                  "pushState to a user:pw@ address (threw: \(r?[1] as? Bool ?? false), now \(href.contains("@") ? "with" : "without") credentials): the page's user:pw@ script is still blocked")
            credentialedPage()
        }
    }

    private func credentialedPage() {
        var c = URLComponents(url: url("127.0.0.1"), resolvingAgainstBaseURL: false)
        c?.user = "user"; c?.password = "pw"
        guard let top = c?.url else { check(false, "a credentialed address"); return finish() }
        // The user-name question (--userinfo-test) answered Continue: this suite is about blocking.
        load(controller, nil, trigger: { [self] in controller.open(top, typed: true, userInfoApproved: true) }) { [self] in
            state(controller) { [self] loaded, _ in
                check(controller.current?.blockingOff == false, "user:pw@ page: blocking is on")
                check(loaded == false, "user:pw@ page: its tracker is still blocked")
                credentials { [self] cred, cred3p in
                    check(cred == true, "user:pw@ page: its own user:pw@ script and image load")
                    check(cred3p == false, "user:pw@ page: another site's user@ script stays blocked (a page can send itself to a user@ address)")
                    finish()
                }
            }
        }
    }

    private func turnedOff(_ tab: Tab) {
        check(controller.siteInfoForCapture == nil, "Site Info closed")
        check(controller.exceptions.blocking.sites == [site127], "the site is excepted: \(controller.exceptions.blocking.sites)")
        check(tab.blockingOff, "the rules left the tab's web view")
        state(controller) { [self] loaded, frame in
            check(loaded == true, "reloaded: the page's tracker loads")
            check(frame == true, "the frame on the page loads it too (the page's site decides)")
            check(tab.blockedOnPage == 0, "nothing blocked on the reloaded page: \(tab.blockedOnPage)")
            filterLists { [self] ep, el in
            check(ep == true, "and EasyPrivacy's rules are off too: /adobe-analytics.js runs")
            check(el == true, "and EasyList's: /jquery.popunder.js runs")
            credentials { [self] cred, cred3p in
            check(cred == true, "and the embedded-credentials rules: the user:pw@ script and image load (WebKit loads them)")
            check(cred3p == true, "and the other site's user@ script loads")
            popover { [self] summary, button in
                check(summary == "Blocking is off for this site until you quit.", "Site Info says it is off: \(summary ?? "nil")")
                check(button?.title == "Turn On Blocking for This Site", "and offers Turn On: \(button?.title ?? "nil")")
                check(controller.shieldLabel.stringValue == "shield off", "the toolbar shield says off: \(controller.shieldLabel.stringValue)")
                shoot("-off") { [self] in
                    shootPopover("-off") { [self] in
                        controller.siteInfoPopoverClose()
                        load(controller, url("localhost")) { [self] in otherSite(tab) }
                    }
                }
            }
            }
            }
        }
    }

    private func otherSite(_ tab: Tab) {
        check(!tab.blockingOff, "another site: the rules are back")
        state(controller) { [self] loaded, frame in
            check(loaded == false, "another site: its tracker is blocked")
            check(frame == false, "the excepted site embedded in another site is still blocked")
            pendingNavigation { [self] in
            load(controller, nil, trigger: { [self] in controller.current?.liveWebView?.goBack() }) { [self] in
                check(controller.current?.liveWebView?.url?.host == "127.0.0.1", "back on the excepted site")
                check(tab.blockingOff, "back: the rules are off again")
                state(controller) { [self] loaded, _ in
                    check(loaded == true, "back: the tracker loads")
                    newTab()
                }
            }
            }
        }
    }

    /// On localhost (blocked), start a navigation to an excepted site that
    /// never answers; the page still on screen must keep its rules.
    private func pendingNavigation(_ then: @escaping () -> Void) {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        guard let listener = try? NWListener(using: params) else { check(false, "a hanging server"); return then() }
        hangListener = listener
        listener.newConnectionHandler = { [weak self] c in c.start(queue: .main); self?.held.append(c) }
        var started = false
        listener.stateUpdateHandler = { [self] state in
            guard case .ready = state, !started, let port = listener.port?.rawValue,
                  let hang = URL(string: "http://127.0.0.1:\(port)/never") else { return }
            started = true
            controller.exceptions.blocking.set(off: true, forPage: hang)
            let wv = controller.current?.liveWebView
            wv?.load(URLRequest(url: hang))
            after(0.6) { [self] in
                // Decided and provisional: WebKit's url already shows the new address.
                let tab = controller.current
                check(wv?.isLoading == true && tab?.committedURL?.host == "localhost" && tab?.pendingBlocking.values.contains(true) == true,
                      "a navigation to the excepted site is decided (off) and pending: loading \(wv?.isLoading == true), "
                      + "on \(tab?.committedURL?.host ?? "-"), decided \(tab?.pendingBlocking ?? [:])")
                let js = "return await new Promise(r => { const s = document.createElement('script');"
                    + " s.src = 'http://localhost:' + location.port + '/tracker.js?mid' + Math.random();"
                    + " s.onload = () => r('loaded'); s.onerror = () => r('blocked'); document.head.appendChild(s); })"
                wv?.callAsyncJavaScript(js, in: nil, in: .page) { [self] r in
                    check((try? r.get()) as? String == "blocked",
                          "the page still on screen stays blocked while it navigates to an excepted site (\((try? r.get()) ?? "error"))")
                    wv?.stopLoading()
                    controller.exceptions.blocking.set(off: false, forPage: hang)
                    listener.cancel()
                    held.forEach { $0.cancel() }
                    after(0.4, then)
                }
            }
        }
        listener.start(queue: .main)
    }

    private func newTab() {
        load(controller, url("127.0.0.1"), newTab: true) { [self] in
            check(controller.current?.blockingOff == true, "a new tab on the site: rules off")
            state(controller) { [self] loaded, _ in
                check(loaded == true, "a new tab on the site: the tracker loads")
                privateWindow()
            }
        }
    }

    private func privateWindow() {
        let pw = BrowserWindowController(initialURL: nil, mode: .private)
        app?.show(pw)
        check(pw.exceptions.blocking.sites.isEmpty, "a private window starts with blocking on everywhere")
        load(pw, url("127.0.0.1")) { [self] in
            state(pw) { [self] loaded, _ in
                check(loaded == false, "private window: the site excepted in normal windows is blocked")
                let tab = pw.current!
                load(pw, nil, trigger: { pw.toggleBlocking(in: tab) }) { [self] in
                    check(pw.exceptions.blocking.sites == [site127], "private window: its own exception")
                    state(pw) { [self] loaded, _ in
                        check(loaded == true, "private window: turned off there, the tracker loads")
                        pw.showSiteInfo(nil)
                        after(0.8) { [self] in
                            let summary = pw.siteInfoForCapture.flatMap { find($0.0, id: "blockingSummary") } as? NSTextField
                            check(summary?.stringValue == "Blocking is off for this site until you close this private window.",
                                  "private Site Info says how long: \(summary?.stringValue ?? "nil")")
                            pw.siteInfoPopoverClose()
                            load(pw, url("localhost")) { [self] in
                                load(pw, nil, trigger: { pw.toggleBlocking(in: pw.current!) }) { [self] in
                                    check(pw.exceptions.blocking.sites == [site127, siteLocal], "private window: a second site")
                                    check(!SiteExceptionStore.shared.blocking.sites.contains(siteLocal),
                                          "the private exception never reaches normal windows: \(SiteExceptionStore.shared.blocking.sites)")
                                    pw.close()
                                    after(0.5) { [self] in turnOn() }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func turnOn() {
        guard let tab = controller.current else { check(false, "a tab in front"); return finish() }
        popover { [self] _, button in
            check(button?.title == "Turn On Blocking for This Site", "normal window still offers Turn On")
            load(controller, nil, trigger: { button?.performClick(nil) }) { [self] in
                check(controller.exceptions.blocking.sites.isEmpty, "turned on: no exception left")
                check(!tab.blockingOff, "turned on: the rules are back in the web view")
                state(controller) { [self] loaded, frame in
                    check(loaded == false, "turned on: the tracker is blocked again")
                    check(frame == false, "turned on: the frame's tracker too")
                    reloadOnce(tab)
                }
            }
        }
    }

    /// View ▸ Reload Without Blocking: once, then ⌘R blocks again.
    private func reloadOnce(_ tab: Tab) {
        let item = NSMenuItem(title: "Reload Without Blocking", action: #selector(BrowserWindowController.reloadWithoutBlocking(_:)), keyEquivalent: "")
        check(controller.validateMenuItem(item), "View ▸ Reload Without Blocking is offered on a blocked page")
        // A same-site navigation that isn't the reload never takes the one-shot.
        tab.skipBlockingSite = BlockingExceptions.site(tab.committedURL)
        load(controller, url("127.0.0.1")) { [self] in
            check(!tab.blockingOff, "a same-site load that isn't the reload stays blocked")
            check(tab.skipBlockingSite == nil, "and its commit drops the one-shot")
            reloadOnceForReal(tab, item)
        }
    }

    private func reloadOnceForReal(_ tab: Tab, _ item: NSMenuItem) {
        load(controller, nil, trigger: { [self] in controller.reloadWithoutBlocking(nil) }) { [self] in
            check(tab.blockingOff && controller.exceptions.blocking.sites.isEmpty, "reloaded once without blocking; the site's setting unchanged")
            check(!controller.validateMenuItem(item), "greyed out while the page is unblocked")
            check(controller.shieldLabel.stringValue == "shield off", "the toolbar shield says off")
            state(controller) { [self] loaded, frame in
                check(loaded == true && frame == true, "once: the page and its frame load the tracker")
                popover { [self] summary, button in
                    check(summary == "Blocking is off on this page until it reloads.", "Site Info says it's this page only: \(summary ?? "nil")")
                    check(button?.title == "Turn On Blocking for This Site", "and offers Turn On")
                    shoot("-once") { [self] in
                        controller.siteInfoPopoverClose()
                        load(controller, nil, trigger: { [self] in controller.reload(nil) }) { [self] in
                            check(!tab.blockingOff, "⌘R after it: blocked again")
                            state(controller) { [self] loaded, _ in
                                check(loaded == false, "⌘R after it: the tracker is blocked")
                                hiding()
                            }
                        }
                    }
                }
            }
        }
    }

    /// EasyList's element hiding: `.ad--300x250` is one of its generic
    /// selectors. EasyList itself turns generic hiding off on local
    /// addresses (`@@://127.0.0.1$generichide`, `@@://localhost:$generichide`),
    /// so the box shows on 127.0.0.1 and is hidden on `[::1]`, which no
    /// exception names; Turn Off on that site shows it again.
    private func hiding() {
        let hiding = ContentBlocker.shared.filterInfo["easylist-hiding"]
        let generic = ContentBlocker.shared.filterInfo["easylist-generic"]
        check((hiding?.rules ?? 0) > 5_000,
              "EasyList's site-specific hiding compiled: \(hiding?.rules ?? 0) rules, \(hiding?.skipped.map(String.init) ?? "cached") skipped")
        check((generic?.rules ?? 0) > 10_000,
              "and its generic hiding (on for this test): \(generic?.rules ?? 0) rules")
        adBox { [self] shown in
            check(shown == true, "127.0.0.1: the ad box shows (EasyList's own generichide exception for local addresses)")
            let v6 = URL(string: "http://[::1]:\(page.port ?? 80)/index.html?hiding=\(UUID().uuidString)")!
            load(controller, v6) { [self] in
                guard let tab = controller.current else { check(false, "a tab in front"); return finish() }
                adBox { [self] shown in
                    check(shown == false, "[::1]: the generic selector hides the ad box")
                    check(!tab.blockingOff, "[::1]: blocking is on")
                    shoot("-hidden") { [self] in
                        load(controller, nil, trigger: { [self] in controller.toggleBlocking(in: tab) }) { [self] in
                            adBox { [self] shown in
                                check(tab.blockingOff && shown == true, "[::1] turned off: the ad box shows (off \(tab.blockingOff))")
                                pushedCredentials()
                            }
                        }
                    }
                }
            }
        }
    }

    /// Whether the page's `.ad--300x250` box (its id is in no list) is displayed.
    private func adBox(_ then: @escaping (Bool?) -> Void) {
        guard let wv = controller.current?.liveWebView else { return then(nil) }
        wv.evaluateJavaScript("getComputedStyle(document.getElementById('zs-test-box')).display !== 'none'") { v, _ in then(v as? Bool) }
    }

    // MARK: Helpers

    /// `trackerLoaded` on the page, and the frame's report (waits for it).
    private func state(_ wc: BrowserWindowController, tries: Int = 30, _ then: @escaping (Bool?, Bool?) -> Void) {
        guard let wv = wc.current?.liveWebView else { return then(nil, nil) }
        wv.evaluateJavaScript("[window.trackerLoaded, window.frameTracker]") { [self] v, _ in
            let a = v as? [Any]
            let frame = a?.count == 2 ? a?[1] as? Bool : nil
            if frame == nil && tries > 0 { return after(0.1) { self.state(wc, tries: tries - 1, then) } }
            then(a?.first as? Bool, frame)
        }
    }

    private func popover(_ then: @escaping (String?, NSButton?) -> Void) {
        controller.showSiteInfo(nil)
        after(0.8) { [self] in
            guard let view = controller.siteInfoForCapture?.0 else { check(false, "Site Info opened"); return then(nil, nil) }
            then((find(view, id: "blockingSummary") as? NSTextField)?.stringValue, find(view, id: "toggleBlocking") as? NSButton)
        }
    }

    private func find(_ v: NSView, id: String) -> NSView? {
        if v.accessibilityIdentifier() == id { return v }
        for s in v.subviews { if let f = find(s, id: id) { return f } }
        return nil
    }

    private func finish() {
        print("blocking-test: \(failures == 0 ? "ALL PASS" : "\(failures) FAILED")")
        let code: Int32 = failures == 0 ? 0 : 1
        // The test rules were compiled into a throwaway store: drop them.
        ContentBlocker.shared.store.removeContentRuleList(forIdentifier: ContentBlocker.testIdentifier) { _ in
            DispatchQueue.main.async { exit(code) }
        }
    }

    private func shoot(_ suffix: String, then: @escaping () -> Void) {
        let url = URL(fileURLWithPath: output.deletingPathExtension().path + suffix + ".png")
        SelfTest.writeWindowPNG(of: controller, to: url) { error in
            if let error { print("blocking-test: screenshot failed \(error)") } else { print("blocking-test: wrote \(url.path)") }
            then()
        }
    }

    private func shootPopover(_ suffix: String, then: @escaping () -> Void) {
        let url = URL(fileURLWithPath: output.deletingPathExtension().path + suffix + "-popover.png")
        if let w = controller.siteInfoForCapture?.0.window, WindowShot.write(w, to: url) {
            print("blocking-test: wrote \(url.path)")
        } else {
            print("blocking-test: popover screenshot failed \(suffix)")
        }
        then()
    }

    /// Loads `url` (or runs `trigger`) and waits for the load to finish.
    private func load(_ wc: BrowserWindowController, _ url: URL?, newTab: Bool = false, trigger: (() -> Void)? = nil,
                      then: @escaping () -> Void) {
        var done = false
        wc.onFinishLoad = { [weak self, weak wc] _ in
            guard !done else { return }
            done = true
            wc?.onFinishLoad = nil
            self?.after(0.4, then)
        }
        if let trigger { trigger() } else if newTab { _ = wc.addTab(url: url) } else if let url { wc.open(url, typed: true) }
    }

    private func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }
}
