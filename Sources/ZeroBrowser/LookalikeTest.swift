import AppKit
import WebKit
import BrowserCore

/// `ZeroBrowser --lookalike-test out.png` (no server: every page is a
/// simulated response at its address, so nothing is looked up or fetched).
/// A Cyrillic-a apple.com, `paypa1.com` and `paypal.com.account-check.xyz`
/// show the "looks like" bar naming the real site; a plain site doesn't;
/// "Go to paypal.com" opens https://paypal.com/ (reported, not loaded);
/// Ignore hides it for that host in this window, and it stays hidden on
/// that host's next page; another tab doesn't show it, and switching back
/// does. PASS/FAIL per check, exit 0 only if all pass.
final class LookalikeTest {
    let controller: BrowserWindowController
    let output: URL
    private var failures = 0

    init(controller: BrowserWindowController, output: URL) {
        self.controller = controller
        self.output = output
    }

    private func check(_ ok: Bool, _ name: String) {
        print("lookalike-test: \(ok ? "PASS" : "FAIL") \(name)")
        if !ok { failures += 1 }
    }

    private var bar: LookalikeBar { controller.lookalikeBar }
    private var shown: Bool { bar.superview != nil && !bar.isHidden }

    /// The page's top edge: right under the bar when it's up, else at the
    /// top of the tab area (nothing of the page hidden under the bar).
    private func pageTopIsRight() -> Bool {
        let box = controller.webContainer
        box.layoutSubtreeIfNeeded()
        guard let wv = controller.current?.liveWebView else { return false }
        let target = shown ? bar.frame.minY : box.bounds.maxY
        return abs(wv.frame.maxY - target) < 0.5 && (!shown || bar.frame.height > 20)
    }

    func run() {
        after(90) { [weak self] in print("lookalike-test: FAIL timed out"); self?.failures += 1; self?.finish() }
        // Blocking rules first: web loads wait for them.
        waitReady { [self] in apple() }
    }

    private func apple() {
        simulate("https://xn--pple-43d.com/login") { [self] in
            check(shown, "a Cyrillic-a apple.com shows the bar")
            check(bar.titleLabel.stringValue == "This site’s name looks like apple.com", "it names apple.com (\(bar.titleLabel.stringValue))")
            check(bar.detailLabel.stringValue.contains("You’re on xn--pple-43d.com"), "and the real host, in punycode")
            check(bar.goButton.title == "Go to apple.com" && !bar.goButton.isHidden, "Go to apple.com is offered")
            check(controller.addressBarText == "https://xn--pple-43d.com/login", "the bar keeps the xn-- address")
            check(pageTopIsRight(), "the page starts under the bar, not behind it")
            shot("-apple") { [self] in paypal() }
        }
    }

    private func paypal() {
        simulate("https://paypa1.com/") { [self] in
            check(shown && bar.titleLabel.stringValue.hasSuffix("paypal.com"), "paypa1.com shows the bar for paypal.com")
            var opened: URL?
            controller.openRealSiteForTest = { opened = $0 }
            bar.goButton.performClick(nil)
            check(opened?.absoluteString == "https://paypal.com/", "Go to opens https://paypal.com/ (\(opened?.absoluteString ?? "nothing"))")
            controller.openRealSiteForTest = nil
            bar.ignoreButton.performClick(nil)
            check(!shown, "Ignore hides it")
            check(pageTopIsRight(), "and the page goes back to the top")
            simulate("https://paypa1.com/account") { [self] in
                check(!shown, "and it stays hidden on that host's next page")
                plain()
            }
        }
    }

    private func plain() {
        simulate("https://example.com/") { [self] in
            check(!shown, "a plain site shows nothing")
            simulate("https://paypal.com.account-check.xyz/signin") { [self] in
                check(shown && bar.goButton.title == "Go to paypal.com", "paypal.com.account-check.xyz shows the bar")
                blob()
            }
        }
    }

    /// The page moves itself to a blob: copy of its own HTML: same site, the
    /// bar stays (cold review: it disappeared).
    private func blob() {
        waitLoad { [self] in
            let address = controller.current?.committedURL?.absoluteString ?? ""
            check(address.hasPrefix("blob:https://paypal.com.account-check.xyz/"), "the page is now a blob: (\(address.prefix(48)))")
            check(shown && bar.goButton.title == "Go to paypal.com", "and the bar is still up")
            tabs()
        }
        let js = "location = URL.createObjectURL(new Blob(['<!doctype html><title>Sign in</title><h1>Sign in again</h1>'], {type: 'text/html'}))"
        controller.current?.liveWebView?.evaluateJavaScript(js) { _, error in
            if let error { print("lookalike-test: blob script: \(error.localizedDescription)") }
        }
    }

    private func tabs() {
        guard let first = controller.current else { return finish() }
        controller.newTab(nil)
        after(0.5) { [self] in
            check(!shown, "a new tab doesn't show it")
            check(pageTopIsRight(), "the new tab's page is at the top")
            controller.select(first)
            after(0.3) { [self] in
                check(shown, "switching back shows it again")
                check(pageTopIsRight(), "and its page under the bar again")
                shot("") { [self] in finish() }
            }
        }
    }

    // MARK: Helpers

    private func simulate(_ address: String, then: @escaping () -> Void) {
        waitLoad(then)
        let html = "<!doctype html><title>Sign in</title><body style='font: 15px -apple-system; margin: 40px'>"
            + "<h1>Sign in</h1><p>Email <input></p><p>Password <input type=password></p></body>"
        controller.current?.liveWebView?.loadSimulatedRequest(URLRequest(url: URL(string: address)!), responseHTML: html)
    }

    private func waitReady(_ then: @escaping () -> Void) {
        if ContentBlocker.shared.isReady { return then() }
        after(0.2) { [weak self] in self?.waitReady(then) }
    }

    private func shot(_ suffix: String, then: @escaping () -> Void) {
        let url = URL(fileURLWithPath: output.deletingPathExtension().path + suffix + ".png")
        SelfTest.writeWindowPNG(of: controller, to: url) { error in
            if error == nil { print("lookalike-test: wrote \(url.path)") }
            then()
        }
    }

    private func finish() {
        print("lookalike-test: \(failures == 0 ? "ALL PASS" : "\(failures) FAILED")")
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
