import AppKit
import WebKit
import BrowserCore

/// `ZeroBrowser --userinfo-test out.png http://127.0.0.1:PORT/index.html`
/// (serve Tests/UserInfoPages with scripts/serve-test-pages.py, which binds
/// ::1 too). Addresses with a user name before the host
/// (`http://paypal.com@127.0.0.1/…`): a clicked link and a page's script
/// navigation ask first with a native sheet naming the real site; Return and
/// Escape go back and nothing loads; a typed one asks too (even for a site a
/// page was refused); Continue loads it and the address bar and tab tooltip
/// show no user name or password; the page's own relative links (same user
/// info) don't ask; a page can't make a declined site ask again; plain
/// addresses never ask; international names show in Unicode unless they
/// could pass for another site. PASS/FAIL per check, exit 0 only if all pass.
final class UserInfoTest {
    let controller: BrowserWindowController
    let output: URL
    let page: URL
    private var failures = 0
    private let port: Int

    init(controller: BrowserWindowController, output: URL, page: URL) {
        self.controller = controller
        self.output = output
        self.page = TestPages.fresh(page)
        port = page.port ?? 80
    }

    private func check(_ ok: Bool, _ name: String) {
        print("userinfo-test: \(ok ? "PASS" : "FAIL") \(name)")
        if !ok { failures += 1 }
    }

    private var tab: Tab? { controller.current }
    private var sheet: NSWindow? { controller.window?.attachedSheet }
    private var alert: NSAlert? { controller.userInfoAlertForTest }
    private var path: String? { tab?.liveWebView?.url?.path }
    private func addr(_ userinfo: String, _ host: String, _ file: String) -> String { "http://\(userinfo)@\(host):\(port)/\(file)" }

    func run() {
        after(90) { [weak self] in print("userinfo-test: FAIL timed out"); self?.failures += 1; self?.finish() }
        waitLoad { [self] in
            check(path == "/index.html", "the start page is up")
            linkAsks()
        }
        controller.open(page, typed: true)
    }

    /// A clicked link to paypal.com@127.0.0.1 asks; Return goes back.
    private func linkAsks() {
        let target = addr("paypal.com", "127.0.0.1", "other.html")
        tab?.liveWebView?.evaluateJavaScript("const a = document.getElementById('a'); a.href = '\(target)'; a.click(); 0")
        after(1.0) { [self] in
            guard let alert, let sheet, sheet === alert.window else { check(false, "a link to paypal.com@127.0.0.1 asks first"); return finish() }
            check(true, "a link to paypal.com@127.0.0.1 asks first")
            check(alert.messageText == "This address opens 127.0.0.1", "the title names the real site (\(alert.messageText))")
            check(alert.informativeText.contains("“paypal.com”") && alert.informativeText.contains("phishing"),
                  "the text explains the user name")
            check(!alert.informativeText.contains("paypal.com@"), "the address in the sheet has no user name")
            check(alert.buttons.count == 2 && alert.buttons[0].title == "Go Back" && alert.buttons[0].keyEquivalent == "\r"
                  && alert.buttons[1].title == "Continue to 127.0.0.1" && alert.buttons[1].hasDestructiveAction,
                  "Return is Go Back; Continue names the site and is destructive")
            check(path == "/index.html", "nothing loaded while asking")
            shoot(sheet) { [self] in
                press("\r", 36, sheet)
                after(1.0) { [self] in
                    check(self.sheet == nil, "Return closes the question")
                    check(path == "/index.html" && tab?.liveWebView?.isLoading == false, "Go Back: the page stays")
                    scriptAsks()
                }
            }
        }
    }

    /// The page's own `location =` to bank.test@[::1] asks; Escape goes back.
    private func scriptAsks() {
        tab?.liveWebView?.evaluateJavaScript("location.href = '\(addr("bank.test", "[::1]", "other.html"))'; 0")
        after(1.0) { [self] in
            guard let alert, let sheet, sheet === alert.window else { check(false, "a page's script navigation asks too"); return finish() }
            check(true, "a page's script navigation asks too")
            check(alert.messageText == "This address opens [::1]", "it names [::1] (\(alert.messageText))")
            press("\u{1b}", 53, sheet)
            after(1.0) { [self] in
                check(self.sheet == nil, "Escape closes the question")
                check(path == "/index.html" && tab?.liveWebView?.url?.host == "127.0.0.1", "Escape: Go Back, the page stays")
                declinedStaysQuiet()
            }
        }
    }

    /// A page trying 127.0.0.1 with a user name again after Go Back: refused without a sheet.
    private func declinedStaysQuiet() {
        tab?.liveWebView?.evaluateJavaScript("location.href = '\(addr("again", "127.0.0.1", "other.html"))'; 0")
        after(1.0) { [self] in
            check(sheet == nil, "a page can't make a declined site ask again")
            check(path == "/index.html", "and it doesn't load")
            typedAsks()
        }
    }

    /// Typed: asks even for the declined site; Continue loads; the bar shows no user info.
    private func typedAsks() {
        guard let url = URL(string: addr("paypal.com:hunter2", "127.0.0.1", "other.html")) else { return finish() }
        controller.open(url, typed: true)
        after(1.0) { [self] in
            guard let alert, let sheet, sheet === alert.window else { check(false, "a typed address with a user name asks"); return finish() }
            check(true, "a typed address with a user name asks")
            check(!alert.informativeText.contains("hunter2") && !alert.messageText.contains("hunter2"), "the password is never shown")
            waitLoad { [self] in
                check(path == "/other.html", "Continue loads the page")
                // WebKit may keep the user info in the page's URL or move it to a credential.
                print("userinfo-test: note: the page's URL user is \(tab?.liveWebView?.url?.user ?? "none")")
                check(tab?.liveWebView?.url?.host == "127.0.0.1", "on the real site")
                let bar = controller.addressBarText
                check(bar == "http://127.0.0.1:\(port)/other.html", "the address bar shows the real site only (\(bar))")
                let tip = controller.tabButtons.first { $0.state == .on }?.toolTip ?? ""
                check(!tip.contains("paypal") && !tip.contains("hunter2"), "the tab tooltip has no user info (\(tip))")
                SelfTest.writeWindowPNG(of: controller, to: output) { [self] error in
                    if error == nil { print("userinfo-test: wrote \(output.path)") }
                    relativeQuiet()
                }
            }
            if let b = alert.buttons.first(where: { $0.title.hasPrefix("Continue") }), sheet === alert.window { b.performClick(nil) }
        }
    }

    /// The accepted page's relative link (same user info) doesn't ask.
    private func relativeQuiet() {
        waitLoad { [self] in
            check(sheet == nil && path == "/index.html", "a relative link on that page loads without asking")
            plainQuiet()
        }
        tab?.liveWebView?.evaluateJavaScript("document.getElementById('rel').click(); 0")
    }

    /// A plain address never asks.
    private func plainQuiet() {
        waitLoad { [self] in
            check(sheet == nil && path == "/other.html" && tab?.liveWebView?.url?.user == nil, "a plain address loads without asking")
            postRefused()
        }
        tab?.liveWebView?.evaluateJavaScript("location.href = 'http://127.0.0.1:\(port)/other.html'; 0")
    }

    /// A page's form POST to a user-name address is refused without a sheet
    /// (Continue would re-send it as the browser's own request).
    private func postRefused() {
        let target = addr("form", "localhost", "result")
        tab?.liveWebView?.evaluateJavaScript("""
            const f = document.createElement('form'); f.method = 'post'; f.action = '\(target)';
            document.body.appendChild(f); f.submit(); 0
            """)
        after(1.5) { [self] in
            check(sheet == nil, "a page's POST to a user-name address doesn't ask")
            check(path == "/other.html" && tab?.liveWebView?.url?.user == nil, "and is refused (the page stays)")
            subframeRefused()
        }
    }

    /// An embedded frame setting `top.location` to a user-name address is
    /// refused without a sheet (Continue would make the page the initiator).
    private func subframeRefused() {
        let target = addr("frame", "localhost", "index.html")
        tab?.liveWebView?.evaluateJavaScript("""
            const fr = document.createElement('iframe');
            fr.srcdoc = "<script>top.location.href = '\(target)';<\\/script>";
            document.body.appendChild(fr); 0
            """)
        after(1.5) { [self] in
            check(sheet == nil, "an embedded frame's top navigation to a user-name address doesn't ask")
            check(path == "/other.html" && tab?.liveWebView?.url?.user == nil, "and is refused (the page stays)")
            pageContinue()
        }
    }

    /// Continue on a page's own navigation: the page navigates again and it loads.
    private func pageContinue() {
        tab?.liveWebView?.evaluateJavaScript("location.href = '\(addr("ok", "localhost", "index.html"))'; 0")
        after(1.0) { [self] in
            guard let alert, let sheet, sheet === alert.window else { check(false, "a page's navigation to ok@localhost asks"); return finish() }
            check(alert.messageText == "This address opens localhost", "it names localhost (\(alert.messageText))")
            waitLoad { [self] in
                check(path == "/index.html" && tab?.liveWebView?.url?.user == "ok" && tab?.liveWebView?.url?.host == "localhost",
                      "Continue: the page's navigation loads (\(tab?.liveWebView?.url?.absoluteString ?? "nil"))")
                check(sheet.isVisible == false && self.sheet == nil, "no second question")
                check(controller.addressBarText == "http://localhost:\(port)/index.html", "the bar shows localhost only (\(controller.addressBarText))")
                idnShown()
            }
            if let b = alert.buttons.first(where: { $0.title.hasPrefix("Continue") }) { b.performClick(nil) }
        }
    }

    /// International names (no network: WebKit commits a simulated
    /// response at the address): a safe one shows in Unicode in the bar and
    /// the tab tooltip, a lookalike stays in its `xn--` form.
    private func idnShown() {
        simulate("https://xn--mnchen-3ya.de/stadt?q=1") { [self] in
            let bar = controller.addressBarText
            check(bar == "https://münchen.de/stadt?q=1", "a safe international name reads in Unicode (\(bar))")
            let tip = controller.tabButtons.first { $0.state == .on }?.toolTip ?? ""
            check(tip == "https://münchen.de/stadt?q=1", "and so does the tab tooltip (\(tip))")
            let shot = URL(fileURLWithPath: output.deletingPathExtension().path + "-idn.png")
            SelfTest.writeWindowPNG(of: controller, to: shot) { [self] _ in
                simulate("https://xn--pple-43d.com/login") { [self] in
                    let bar = controller.addressBarText
                    check(bar == "https://xn--pple-43d.com/login", "a Cyrillic-a apple.com stays in punycode (\(bar))")
                    let shot = URL(fileURLWithPath: output.deletingPathExtension().path + "-idn-spoof.png")
                    SelfTest.writeWindowPNG(of: controller, to: shot) { [self] _ in finish() }
                }
            }
        }
    }

    private func simulate(_ address: String, then: @escaping () -> Void) {
        waitLoad(then)
        let html = "<!doctype html><title>IDN</title><h1 style='font: 32px -apple-system'>International name</h1>"
        tab?.liveWebView?.loadSimulatedRequest(URLRequest(url: URL(string: address)!), responseHTML: html)
    }

    private func finish() {
        print("userinfo-test: \(failures == 0 ? "ALL PASS" : "\(failures) FAILED")")
        let code: Int32 = failures == 0 ? 0 : 1
        DispatchQueue.main.async { exit(code) }
    }

    // MARK: Helpers

    private func press(_ chars: String, _ code: UInt16, _ window: NSWindow) {
        window.makeKey()
        if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                    context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code) {
            NSApp.postEvent(e, atStart: false)
        }
    }

    private func shoot(_ sheet: NSWindow, then: @escaping () -> Void) {
        let url = URL(fileURLWithPath: output.deletingPathExtension().path + "-sheet.png")
        if WindowShot.write(sheet, to: url) { print("userinfo-test: wrote \(url.path)") }
        let win = URL(fileURLWithPath: output.deletingPathExtension().path + "-asking.png")
        SelfTest.writeWindowPNG(of: controller, to: win) { error in
            if error == nil { print("userinfo-test: wrote \(win.path)") }
            then()
        }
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
