import AppKit
import BrowserCore
import WebKit

/// `ZeroBrowser --geo-test out.png http://127.0.0.1:PORT/index.html` (serve
/// Tests/GeoPages). A page's "use my location" reaches the browser's
/// question (before, WebKit refused every site without asking); the question
/// names the site, Don't Allow is the default and Allow starts disabled;
/// Don't Allow lasts for the tab until you type an address; Allow is kept
/// and answered without a question; a background tab is refused; an
/// embedded frame is named with its page; a tab gets 3 questions a page;
/// Stop Allowing Location forgets it and reloads the page. Grants reach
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
            check(alert.buttons.last?.isEnabled == false, "Allow starts disabled")
            after(1.2) { [self] in
                check(alert.buttons.last?.isEnabled == true, "and is armed after a calm moment")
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

    private func background() {
        guard let first = controller.current, let firstWV = first.liveWebView else { return finish() }
        controller.newTab(nil)
        after(0.8) { [self] in
            ask(in: firstWV) { [self] d in
                check(d == "deny:backgroundTab" && controller.locationAlertForTest == nil, "a background tab is refused without a question (got \(d))")
                controller.select(first)
                after(0.5) { [self] in stopAllowing() }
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
                        finish()
                    }
                }
                controller.stopAllowingLocation(onTop: site)
            }
        }
        js("document.getElementById('f').submit(); 'ok'") { _ in }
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
