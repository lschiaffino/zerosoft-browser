import AppKit
import BrowserCore
import WebKit

/// `ZeroBrowser --geo-test out.png http://127.0.0.1:PORT/index.html` (serve
/// Tests/GeoPages). A page's "use my location" reaches the browser's
/// question (before, WebKit refused every site without asking); the question
/// names the site, Don't Allow is the default and Allow starts disabled;
/// Don't Allow lasts for the tab until you type an address; Allow This
/// Time answers again without a question on that page only, and the next
/// page asks; Allow is kept and answered without a question; a background tab is refused; an
/// embedded frame is named with its page; a tab gets 3 questions a page;
/// Stop Allowing Location forgets it and reloads the page; a page that
/// sends the tab on to another site by itself gets no fresh questions there
/// (the user's own navigation does). Grants reach
/// WebKit as denies (`LocationTestHooks.neverGrant`): no Location Services.
/// Writes out.png (the question on the page). Prints PASS/FAIL, exits 0 only if all pass.
final class GeoTest {
    let controller: BrowserWindowController
    let output: URL
    let page: URL
    private var failures = 0
    private var decisions: [String] = []

    init(controller: BrowserWindowController, output: URL, page: URL) {
        self.controller = controller
        self.output = output
        self.page = page
    }

    private func check(_ ok: Bool, _ name: String) {
        print("geo-test: \(ok ? "PASS" : "FAIL") \(name)")
        if !ok { failures += 1 }
    }

    private var site: String { MediaSite.key(page) }
    private var wv: WKWebView? { controller.current?.liveWebView }

    func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        LocationTestHooks.neverGrant = true
        MediaTestHooks.assumeActive = true // the headless app is never active
        LocationTestHooks.onDecision = { [weak self] d, _ in self?.decisions.append(d) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) { [weak self] in
            print("geo-test: FAIL timed out"); self?.failures += 1; self?.finish()
        }
        waitLoad { [self] in pageAsks() }
        controller.open(page, typed: true)
    }

    private func js(_ code: String, _ then: @escaping (String) -> Void) {
        wv?.evaluateJavaScript(code) { v, _ in then(v as? String ?? "\(v ?? "nil")") }
    }

    /// A request as WebKit makes it, from the current tab (or `webView`).
    private func ask(host: String? = nil, in webView: WKWebView? = nil, _ then: @escaping (String) -> Void) {
        guard let w = webView ?? wv else { return then("no web view") }
        let before = decisions.count
        controller.handleLocationRequest(in: w, scheme: "http", host: host ?? page.host ?? "", port: page.port ?? 80) { _ in }
        after(0.3) { [self] in then(decisions.count > before ? decisions[before] : "pending") }
    }

    /// The page's own button, through WebKit: the question comes up.
    private func pageAsks() {
        js("String(hasApi)") { [self] v in check(v == "true", "the page has navigator.geolocation") }
        wv?.callAsyncJavaScript("ask(); return 'ok'", arguments: [:], in: nil, in: .page) { _ in }
        waitFor({ [self] in controller.locationAlertForTest != nil }) { [self] ok in
            check(ok, "the page's \u{201C}use my location\u{201D} asks the browser (WebKit called the delegate)")
            guard let alert = controller.locationAlertForTest else { return finish() }
            check(alert.messageText == "Allow \u{201C}\(site)\u{201D} to use your location?", "the question names the site (got \(alert.messageText))")
            check(alert.window.sheetParent === controller.window, "it is a sheet on the browser window")
            check(alert.buttons.first?.title == "Don\u{2019}t Allow" && alert.buttons.first?.keyEquivalent == "\r", "Don\u{2019}t Allow is the default (Return)")
            check(alert.buttons.map(\.title) == ["Don\u{2019}t Allow", "Allow This Time", "Allow"],
                  "buttons: Don\u{2019}t Allow, Allow This Time, Allow (got \(alert.buttons.map(\.title)))")
            check(alert.buttons.dropFirst().allSatisfy { !$0.isEnabled && $0.keyEquivalent.isEmpty },
                  "both Allows start disabled, with no key")
            check(alert.informativeText.contains("Allow This Time lasts while this page is open"), "the text says how long each lasts")
            after(1.2) { [self] in
                check(alert.buttons.dropFirst().allSatisfy(\.isEnabled), "and are armed after a calm moment")
                SelfTest.writeWindowPNG(of: controller, to: output) { [self] _ in
                    controller.window?.endSheet(alert.window, returnCode: .alertFirstButtonReturn)
                    after(0.6) { [self] in
                        check(decisions.last == "deny:asked", "Don\u{2019}t Allow refuses (got \(decisions.last ?? "none"))")
                        js("JSON.stringify(log)") { [self] v in
                            check(v.contains("error:1"), "and the page gets PERMISSION_DENIED (log \(v))")
                            refusedStays()
                        }
                    }
                }
            }
        }
    }

    private func refusedStays() {
        ask { [self] d in
            check(d == "deny:refusedBefore" && controller.locationAlertForTest == nil, "asked again: refused without a question (got \(d))")
            // Typing the address starts over.
            waitLoad { [self] in
                ask { [self] _ in
                    check(controller.locationAlertForTest != nil, "after typing the address the site may ask again")
                    if let a = controller.locationAlertForTest { controller.window?.endSheet(a.window, returnCode: .alertSecondButtonReturn) }
                    after(0.5) { [self] in allowThisTime() }
                }
            }
            controller.open(page, typed: true)
        }
    }

    /// Allow This Time: this page only. Asked again on it, no question; not
    /// in the remembered grants; the next page (the address typed again)
    /// asks again.
    private func allowThisTime() {
        check(decisions.last == "grant:once", "Allow This Time grants (got \(decisions.last ?? "none"))")
        check(!controller.exceptions.location.isAllowed(frame: site, top: site), "but isn't remembered for the site")
        check(controller.current?.pageLocation.isAllowed(frame: site, top: site) == true, "it is kept for the tab's page")
        ask { [self] d in
            check(d == "grant:thisPage" && controller.locationAlertForTest == nil, "asked again on the same page: answered without a question (got \(d))")
            waitLoad { [self] in
                check(controller.current?.pageLocation.isEmpty == true, "the next page starts without it")
                ask { [self] _ in
                    check(controller.locationAlertForTest != nil, "the next page asks again")
                    if let a = controller.locationAlertForTest { controller.window?.endSheet(a.window, returnCode: .alertThirdButtonReturn) }
                    after(0.5) { [self] in
                        check(decisions.last == "grant:asked", "Allow grants (got \(decisions.last ?? "none"))")
                        check(controller.exceptions.location.isAllowed(frame: site, top: site), "and is remembered for the site")
                        ask { [self] d in
                            check(d == "grant:remembered" && controller.locationAlertForTest == nil, "asked again: answered without a question (got \(d))")
                            embedded()
                        }
                    }
                }
            }
            controller.open(page, typed: true)
        }
    }

    /// A frame from another site is named with the page it sits on, and its
    /// answer is its own. Questions per page are capped.
    private func embedded() {
        ask(host: "localhost") { [self] _ in
            let title = controller.locationAlertForTest?.messageText ?? ""
            check(title.contains("\u{201C}localhost:\(page.port ?? 80)\u{201D}, embedded in \u{201C}\(site)\u{201D}"), "an embedded frame is named with its page (got \(title))")
            controller.dismissPageDialog()
            after(0.5) { [self] in
                check(decisions.last == "deny:dismissed" && controller.locationAlertForTest == nil, "dismissed: refused, nothing kept")
                check(!controller.exceptions.location.isAllowed(frame: "localhost:\(page.port ?? 80)", top: site), "the site's grant doesn't cover the frame")
                ask(host: "localhost") { [self] _ in
                    controller.dismissPageDialog()
                    after(0.5) { [self] in
                        ask(host: "localhost") { [self] d in
                            check(d == "deny:tooManyQuestions" && controller.locationAlertForTest == nil, "the 4th question on a page is refused without asking (got \(d))")
                            background()
                        }
                    }
                }
            }
        }
    }

    /// "Not now" requests wait instead of being refused (WebKit would keep a
    /// refusal for the page's whole life): one behind another sheet comes up
    /// when that sheet closes; one from a background tab when the tab is in
    /// front; one whose page leaves meanwhile is refused.
    private func background() {
        waitLoad { [self] in
            guard let first = controller.current, let firstWV = first.liveWebView else { return finish() }
            // Two embedded frames (the page itself is allowed by now).
            ask(host: "localhost") { [self] _ in
                let a = controller.locationAlertForTest
                check(a != nil, "after typing the address: the frame asks again")
                ask(host: "::1") { [self] d in
                    check(d == "wait:busy", "a request while a question is up waits (got \(d))")
                    if let a { controller.window?.endSheet(a.window, returnCode: .alertFirstButtonReturn) }
                    waitFor({ [self] in controller.locationAlertForTest?.messageText.contains("[::1]") == true }) { [self] ok in
                        check(ok, "and comes up once that question is answered")
                        controller.dismissPageDialog()
                        after(0.5) { [self] in inBackground(first, firstWV) }
                    }
                }
            }
        }
        controller.open(page, typed: true)
    }

    private func inBackground(_ first: Tab, _ firstWV: WKWebView) {
        controller.newTab(nil)
        after(0.8) { [self] in
            ask(host: "::1", in: firstWV) { [self] d in
                check(d == "wait:backgroundTab" && controller.locationAlertForTest == nil,
                      "a background tab's request waits, no question over the other tab (got \(d))")
                ask(host: "::1", in: firstWV) { [self] d in
                    check(d == "deny:backgroundTab", "one location request waits at a time: the next is refused (got \(d))")
                    ask(host: "localhost", in: firstWV) { [self] d in
                        check(d == "deny:refusedBefore", "a frame already refused isn't held: refused at once (got \(d))")
                        // The camera has its own slot: a location request can't crowd it out.
                        var media: [String] = []
                        MediaTestHooks.onDecision = { d, _, _ in media.append(d) }
                        MediaTestHooks.neverGrant = true
                        controller.handleMediaRequest(in: firstWV, scheme: "http", host: page.host ?? "", port: page.port ?? 80, kind: .camera) { _ in }
                        check(media.last == "wait:backgroundTab", "a camera request from the same background tab waits too (got \(media.last ?? "none"))")
                        controller.select(first)
                        // Back in front: the camera (first by kind) is asked, location waits behind its sheet.
                        waitFor({ [self] in controller.pageDialog != nil }) { [self] ok in
                            check(ok && controller.locationAlertForTest == nil, "back in front, the tab asks its waiting requests, one sheet at a time")
                            controller.dismissPageDialog()
                            after(0.8) { [self] in
                                check(media.last == "deny:dismissed", "the camera question was the one shown (got \(media.last ?? "none"))")
                                // That was the page's 3rd question: location, decided again, is over the budget.
                                check(decisions.last == "deny:tooManyQuestions" && controller.pageDialog == nil,
                                      "the waiting location request is decided again when the sheet ends: the budget still holds (got \(decisions.last ?? "none"))")
                                MediaTestHooks.onDecision = nil
                                pageLeaves(first, firstWV)
                            }
                        }
                    }
                }
            }
        }
    }

    private func pageLeaves(_ first: Tab, _ firstWV: WKWebView) {
        // A fresh page budget (typed address), then the tab goes to the background.
        waitLoad { [self] in
            controller.newTab(nil)
            after(0.8) { [self] in pageLeavesInBackground(first, firstWV) }
        }
        controller.open(page, typed: true)
    }

    private func pageLeavesInBackground(_ first: Tab, _ firstWV: WKWebView) {
        do {
            ask(host: "::1", in: firstWV) { [self] d in
                check(d == "wait:backgroundTab", "waiting again in the background (got \(d))")
                var c = URLComponents(url: page, resolvingAgainstBaseURL: false)!
                c.queryItems = [URLQueryItem(name: "n", value: "1")]
                firstWV.load(URLRequest(url: c.url!))
                after(1.0) { [self] in
                    check(decisions.last == "deny:backgroundTab", "its page leaves: refused (got \(decisions.last ?? "none"))")
                    controller.select(first)
                    after(0.8) { [self] in
                        check(controller.locationAlertForTest == nil, "and nothing is asked when the tab comes back")
                        stopAllowing()
                    }
                }
            }
        }
    }

    private func stopAllowing() {
        js("window.log.push('before-stop'); 'ok'") { [self] _ in
            waitLoad { [self] in
                check(!controller.exceptions.location.isAllowed(onTop: site), "Stop Allowing Location forgets the site")
                js("JSON.stringify(log)") { [self] v in
                    check(!v.contains("before-stop"), "and reloads its page, which WebKit's own grant lives in (log \(v))")
                    formResult()
                }
            }
            controller.stopAllowingLocation(onTop: site)
        }
    }

    /// On a form result page, Stop Allowing still replaces the page: a
    /// reload would stop at the resend question, whose Cancel keeps the old
    /// page (and its live grant).
    private func formResult() {
        waitLoad { [self] in
            guard let tab = controller.current else { return finish() }
            check(tab.committedURL?.path == "/result", "a form result page is shown")
            controller.exceptions.location.allow(frame: site, top: site)
            js("window.oldPage = 1; 'ok'") { [self] _ in
                let generation = tab.pageGeneration
                waitLoad { [self] in
                    check(tab.pageGeneration != generation, "Stop Allowing on a form result: a new page commits")
                    check(controller.window?.attachedSheet == nil && controller.resubmitAlertForTest == nil, "without the resend question")
                    js("String(window.oldPage)") { [self] v in
                        check(v == "undefined", "and the old page, with its grant, is gone (oldPage \(v))")
                        check(!controller.exceptions.location.isAllowed(onTop: site), "the grant is forgotten")
                        hopping()
                    }
                }
                controller.stopAllowingLocation(onTop: site)
            }
        }
        js("document.getElementById('f').submit(); 'ok'") { _ in }
    }

    /// The question budget is the tab's, refilled only by the user: a page
    /// that spent it and sends the tab on to another site by itself (no
    /// user gesture) gets no new questions there; the user's own navigation
    /// to another site does.
    private func hopping() {
        waitLoad { [self] in spend(MediaTabState.maxQuestionsPerPage) }
        controller.open(page, typed: true)
    }

    private func spend(_ left: Int) {
        guard left > 0 else {
            return ask { [self] d in
                check(d == "deny:tooManyQuestions", "budget spent on the first site (got \(d))")
                hop()
            }
        }
        ask { [self] _ in
            check(controller.locationAlertForTest != nil, "question \(MediaTabState.maxQuestionsPerPage - left + 1) of the budget is shown")
            controller.dismissPageDialog()
            after(0.5) { [self] in spend(left - 1) }
        }
    }

    private var port: Int { page.port ?? 80 }

    private func hop() {
        // The page's own script clicks a link, with no user gesture
        // (evaluateJavaScript would hand it one). WebKit reports it as
        // .linkActivated, which History counts as the user's: not enough here.
        let other = "http://localhost:\(port)\(page.path)"
        waitLoad { [self] in
            check(controller.current?.committedURL?.host == "localhost", "the page sent the tab on to another site by itself (a script a.click())")
            ask(host: "localhost") { [self] d in
                check(d == "deny:tooManyQuestions" && controller.locationAlertForTest == nil,
                      "that site gets no fresh questions: refused without asking (got \(d))")
                var media: [String] = []
                MediaTestHooks.onDecision = { d, _, _ in media.append(d) }
                guard let w = wv else { check(false, "web view"); return finish() }
                controller.handleMediaRequest(in: w, scheme: "http", host: "localhost", port: port, kind: .camera) { _ in }
                after(0.3) { [self] in
                    MediaTestHooks.onDecision = nil
                    check(media.first == "deny:tooManyQuestions" && controller.pageDialog == nil,
                          "nor a camera question: the budget is shared (got \(media.first ?? "none"))")
                    let shot = output.deletingPathExtension().appendingPathExtension("hopped.png")
                    SelfTest.writeWindowPNG(of: controller, to: shot) { [self] _ in userHop() }
                }
            }
        }
        let sel = NSSelectorFromString("_evaluateJavaScriptWithoutUserGesture:completionHandler:")
        guard let w = wv, w.responds(to: sel) else { check(false, "no-gesture script SPI"); return finish() }
        typealias Eval = @convention(c) (AnyObject, Selector, NSString, @escaping @convention(block) (Any?, Error?) -> Void) -> Void
        unsafeBitCast(w.method(for: sel), to: Eval.self)(w, sel, "const a = document.createElement('a'); a.href = '\(other)'; document.body.append(a); a.click(); 1" as NSString) { _, _ in }
    }

    private func userHop() {
        // The user's own click on a link to a third site (evaluateJavaScript runs with a user gesture).
        waitLoad { [self] in
            check(controller.current?.committedURL?.host == "::1", "the user went on to a third site")
            ask(host: "::1") { [self] _ in
                let title = controller.locationAlertForTest?.messageText ?? ""
                check(title.contains("[::1]:\(port)"), "there the site may ask again (got \(title.isEmpty ? "no question" : title))")
                controller.dismissPageDialog()
                after(0.5) { [self] in spendThenPopstate(MediaTabState.maxQuestionsPerPage - 1) }
            }
        }
        js("const a = document.createElement('a'); a.href = 'http://[::1]:\(port)\(page.path)'; document.body.append(a); a.click(); 'ok'") { _ in }
    }

    /// Page-world script with no user gesture (evaluateJavaScript would hand the page one).
    private func pageScript(_ code: String, _ then: @escaping () -> Void = {}) {
        let sel = NSSelectorFromString("_evaluateJavaScriptWithoutUserGesture:completionHandler:")
        guard let w = wv, w.responds(to: sel) else { check(false, "no-gesture script SPI"); return finish() }
        typealias Eval = @convention(c) (AnyObject, Selector, NSString, @escaping @convention(block) (Any?, Error?) -> Void) -> Void
        unsafeBitCast(w.method(for: sel), to: Eval.self)(w, sel, code as NSString) { _, _ in then() }
    }

    /// The user's Back vouches only for the entry it goes to: Back onto a
    /// pushState entry never reaches the policy decision, and the page's
    /// popstate handler sending the tab further back (to another site)
    /// doesn't borrow it. The user's own Forward then does refill.
    private func spendThenPopstate(_ left: Int) {
        guard left == 0 else {
            return ask(host: "::1") { [self] _ in
                controller.dismissPageDialog()
                after(0.5) { [self] in spendThenPopstate(left - 1) }
            }
        }
        ask(host: "::1") { [self] d in
            check(d == "deny:tooManyQuestions", "budget spent on the third site too (got \(d))")
            pageScript("history.pushState({}, '', '#trap'); addEventListener('popstate', () => history.go(-1)); 1") { [self] in
                waitLoad { [self] in
                    check(controller.current?.committedURL?.host == "localhost",
                          "the page's popstate handler took the user's Back on to another site (at \(controller.current?.committedURL?.host ?? "nil"))")
                    ask(host: "localhost") { [self] d in
                        check(d == "deny:tooManyQuestions" && controller.locationAlertForTest == nil,
                              "and gets no fresh questions there: the Back was for the pushState entry (got \(d))")
                        waitLoad { [self] in
                            check(controller.current?.committedURL?.host == "::1", "the user's own Forward goes to the third site")
                            ask(host: "::1") { [self] _ in
                                check(controller.locationAlertForTest != nil, "and refills the budget there")
                                controller.dismissPageDialog()
                                after(0.5) { [self] in finish() }
                            }
                        }
                        controller.goForward(nil)
                    }
                }
                after(0.3) { [self] in controller.goBack(nil) }
            }
        }
    }

    private func waitFor(_ cond: @escaping () -> Bool, tries: Int = 50, _ then: @escaping (Bool) -> Void) {
        if cond() { return after(0.3) { then(true) } }
        if tries == 0 { return then(false) }
        after(0.1) { [self] in waitFor(cond, tries: tries - 1, then) }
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

    private func finish() {
        print("geo-test: \(failures == 0 ? "ALL PASS" : "\(failures) FAILED")")
        let code: Int32 = failures == 0 ? 0 : 1
        DispatchQueue.main.async { exit(code) }
    }

    private func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }
}
