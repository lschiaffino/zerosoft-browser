import AppKit
import BrowserCore
import WebKit

/// `ZeroBrowser --watchdog-test out.png http://127.0.0.1:PORT/index.html`
/// (serve Tests/BlockingPages; `localhost` must reach the same server).
///
/// The blocker's compile never answers for EasyList and its element hiding
/// (a test hang), and the watchdog is cut to `timeout` seconds. Checks: the
/// start page says the rules are being prepared; a typed address waits for
/// them; at the deadline it loads with the lists that are in (the test
/// rule still blocks the page's localhost tracker); the shield's tooltip and
/// a new start page name the lists that are off until the next launch.
/// With `--hang-starter` the starter list (the `user:pw@` rules) hangs too:
/// past the deadline the typed page still waits (never loads unprotected),
/// and the open start page says the starter list is stuck.
/// PASS/FAIL per check, exit 0 only if all pass.
final class WatchdogTest {
    static let timeout: TimeInterval = 20
    static let hangStarter = CommandLine.arguments.contains("--hang-starter")
    static let hung: Set<String> = ["easylist", "easylist-hiding"]
    static var hungInRun: Set<String> { hangStarter ? hung.union(["starter"]) : hung }

    let controller: BrowserWindowController
    let output: URL
    let page: URL
    private var failures = 0
    private let started = Date()

    init(controller: BrowserWindowController, output: URL, page: URL) {
        self.controller = controller
        self.output = output
        self.page = TestPages.fresh(page)
    }

    private func check(_ ok: Bool, _ name: String) {
        print("watchdog-test: \(ok ? "PASS" : "FAIL") \(name)")
        if !ok { failures += 1 }
    }

    private var seconds: Double { Date().timeIntervalSince(started) }

    func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        after(Self.timeout + 40) { [weak self] in print("watchdog-test: FAIL timed out"); self?.failures += 1; self?.finish() }
        startPageText(controller.current) { [self] text in
            check(!ContentBlocker.shared.isReady && text.hasPrefix("Tracker and ad blocking: preparing"),
                  "the start page says the rules are being prepared: \(text)")
            if Self.hangStarter { return starterStays(controller.current) }
            var loaded = false
            controller.onFinishLoad = { [self] tab in
                guard !loaded, tab.committedURL?.host == "127.0.0.1" else { return }
                loaded = true
                atDeadline(tab)
            }
            controller.open(page, typed: true)
            after(3) { [self] in
                check(!loaded && !ContentBlocker.shared.isReady, "a typed address waits for the rules (3 s in, nothing loaded)")
            }
        }
    }

    /// The starter list never answers: a typed page in a second tab never
    /// loads, and the first tab's start page says why.
    private func starterStays(_ first: Tab?) {
        var loaded = false
        controller.onFinishLoad = { tab in if tab.committedURL?.host == "127.0.0.1" { loaded = true } }
        let second = controller.addTab(url: nil)
        after(0.5) { [self] in
            controller.open(page, typed: true)
            after(Self.timeout + 4) { [self] in
                check(!loaded && !ContentBlocker.shared.isReady && ContentBlocker.shared.starterStuck,
                      "past the deadline, a page still waits for the starter list (loaded: \(loaded))")
                check(ContentBlocker.shared.timedOutLists == Self.hung.sorted(), "the other hung lists are timed out: \(ContentBlocker.shared.timedOutLists)")
                check(second.committedURL?.host != "127.0.0.1", "nothing committed in the waiting tab: \(second.committedURL?.absoluteString ?? "nil")")
                if let first { controller.select(first) }
                startPageText(first) { [self] text in
                    check(text == CompileProgress.starterStuckText, "the open start page says the starter list is stuck: \(text)")
                    let shot = URL(fileURLWithPath: output.deletingPathExtension().path + "-stuck.png")
                    SelfTest.writeWindowPNG(of: controller, to: shot) { [self] _ in finish() }
                }
            }
        }
    }

    private func atDeadline(_ tab: Tab) {
        let s = seconds
        print("watchdog-test: the page loaded \(Int(s * 1000)) ms in")
        check(ContentBlocker.shared.isReady && s >= Self.timeout - 2, "it loads once the watchdog fires (\(Int(s)) s, deadline \(Int(Self.timeout)) s)")
        check(ContentBlocker.shared.timedOutLists == Self.hung.sorted(), "the hung lists are left out: \(ContentBlocker.shared.timedOutLists)")
        check(ContentBlocker.shared.filterInfo["easyprivacy"] != nil, "EasyPrivacy, which answered, is in")
        after(1.5) { [self] in
            check(tab.blockedOnPage >= 1, "the lists that are in still block the page's tracker: \(tab.blockedOnPage) blocked")
            let tip = controller.shieldLabel.toolTip ?? ""
            check(tip.contains("EasyList and EasyList element hiding didn't finish compiling: off until the next launch"),
                  "the shield's tooltip names the lists that are off: \(tip)")
            SelfTest.writeWindowPNG(of: controller, to: output) { [self] _ in
                let fresh = controller.addTab(url: nil)
                after(1.0) { [self] in
                    startPageText(fresh) { [self] text in
                        check(text.contains("rules compiled into WebKit. EasyList and EasyList element hiding didn't finish compiling and are off until the next launch."),
                              "a new start page names them: \(text)")
                        let shot = URL(fileURLWithPath: output.deletingPathExtension().path + "-start.png")
                        SelfTest.writeWindowPNG(of: controller, to: shot) { [self] _ in finish() }
                    }
                }
            }
        }
    }

    private func startPageText(_ tab: Tab?, then: @escaping (String) -> Void, tries: Int = 40) {
        tab?.liveWebView?.evaluateJavaScript("(document.getElementById('\(StartPage.rulesID)') || {}).textContent || ''") { [self] v, _ in
            let text = v as? String ?? ""
            if text.isEmpty, tries > 0 { return after(0.1) { [self] in startPageText(tab, then: then, tries: tries - 1) } }
            then(text)
        }
    }

    private func finish() {
        print("watchdog-test: \(failures == 0 ? "ALL PASS" : "\(failures) FAILED")")
        let code: Int32 = failures == 0 ? 0 : 1
        DispatchQueue.main.async { exit(code) }
    }

    private func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }
}
