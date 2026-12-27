import AppKit
import WebKit

/// `ZeroBrowser --crash-test out.png http://127.0.0.1:PORT/index.html`:
/// kills tabs' WebContent processes for real (SIGKILL, what a crash or
/// macOS's memory killer does) and checks the recovery: the front tab
/// reloads once, a second crash shows the crash panel (out.png) instead of
/// looping, a background tab reloads only when selected, and a form result
/// is never re-posted.
final class CrashTest {
    let controller: BrowserWindowController
    let output: URL
    let page: URL
    private var failures = 0
    private var main: Tab?

    init(controller: BrowserWindowController, output: URL, page: URL) {
        self.controller = controller
        self.output = output
        self.page = page
    }

    private func check(_ ok: Bool, _ name: String) {
        print("crash-test: \(ok ? "PASS" : "FAIL") \(name)")
        if !ok { failures += 1 }
    }

    func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) { [weak self] in
            print("crash-test: FAIL timed out"); self?.failures += 1; self?.finish()
        }
        main = controller.current
        load(page, in: main) { [self] in frontReload() }
    }

    // MARK: Steps

    private func frontReload() {
        guard let tab = main else { return finish() }
        let pid1 = Self.pid(tab)
        check(pid1 > 0, "page has a WebContent process (\(pid1))")
        waitLoad(tab) { [self] in
            let pid2 = Self.pid(tab)
            check(pid2 > 0 && pid2 != pid1, "front tab reloaded itself in a new process (\(pid1) → \(pid2))")
            check(tab.liveWebView?.title == "Dialog test page" && controller.crashPanel.superview == nil, "page is back, no panel")
            secondCrash()
        }
        kill(pid1, SIGKILL)
    }

    private func secondCrash() {
        guard let tab = main else { return finish() }
        kill(Self.pid(tab), SIGKILL)
        after(2.0) { [self] in
            let shown = controller.crashPanel.superview != nil
            check(shown && controller.crashPanel.titleLabel.stringValue == "This page keeps crashing", "second crash: panel instead of a reload loop")
            check(Self.pid(tab) == 0, "and no new process was started")
            check(controller.crashPanel.detailLabel.stringValue.hasPrefix("127.0.0.1"), "panel names the site")
            check(tab.displayTitle == "Dialog test page" && controller.addressBarText == page.absoluteString,
                  "tab and address bar still show the crashed page (\(tab.displayTitle), \(controller.addressBarText))")
            // Clicking the tab that is already selected re-adds its web view on top.
            controller.select(tab)
            let views = controller.crashPanel.superview?.subviews ?? []
            let panelIndex = views.firstIndex { $0 === controller.crashPanel }, webIndex = views.firstIndex { $0 === tab.liveWebView }
            check(panelIndex != nil && webIndex != nil && panelIndex! > webIndex!, "panel stays above the page after re-selecting the tab")
            let closed = tab.closedSnapshot(index: 0)
            check(closed.url == page && closed.title == "Dialog test page", "a closed crashed tab reopens as its page, not the start page")
            // The dead page can't be snapshotted: a blank page image.
            let blank = NSImage(size: NSSize(width: 10, height: 10))
            SelfTest.writeWindowPNG(of: controller, to: output, webImage: blank) { [self] error in
                check(error == nil, "screenshot \(output.lastPathComponent)")
                waitLoad(tab) { [self] in
                    check(controller.crashPanel.superview == nil && tab.liveWebView?.title == "Dialog test page" && Self.pid(tab) > 0,
                          "Reload in the panel brings the page back")
                    background()
                }
                controller.crashPanel.reloadButton.performClick(nil)
            }
        }
    }

    /// A background tab whose process dies stays quiet until it is selected.
    private func background() {
        controller.newTab(nil)
        let b = controller.current
        load(page, in: b) { [self] in
            guard let b else { return finish() }
            controller.newTab(nil) // c is in front now
            after(1.0) { [self] in
                kill(Self.pid(b), SIGKILL)
                after(1.5) { [self] in
                    check(b.reloadOnSelect && Self.pid(b) == 0, "background tab waits, no reload in the background")
                    waitLoad(b) { [self] in
                        check(Self.pid(b) > 0 && b.liveWebView?.title == "Dialog test page" && controller.crashPanel.superview == nil,
                              "selecting it reloads it")
                        postResult()
                    }
                    controller.select(b)
                }
            }
        }
    }

    /// A page that is the result of a form POST is never sent again by itself.
    private func postResult() {
        guard let tab = controller.current else { return finish() }
        waitLoad(tab) { [self] in
            check(tab.committedWasPost, "page is a form result")
            kill(Self.pid(tab), SIGKILL)
            after(2.0) { [self] in
                check(controller.crashPanel.superview != nil && controller.crashPanel.titleLabel.stringValue == "This page crashed"
                      && controller.crashPanel.detailLabel.stringValue.contains("form"), "form result: panel, not a silent re-post")
                check(Self.pid(tab) == 0, "nothing was re-sent")
                waitLoad(tab) { [self] in
                    check(!tab.committedWasPost && controller.crashPanel.superview == nil, "\u{2318}R loads the address without the form")
                    // The server counts POSTs: the harness script expects exactly one.
                    print("crash-test: expect exactly 1 POST /form-result in the server log")
                    finish()
                }
                controller.reload(nil) // ⌘R / toolbar Reload, not the panel's button
            }
        }
        tab.liveWebView?.evaluateJavaScript(
            "const f = document.createElement('form'); f.method = 'post'; f.action = '/form-result'; document.body.append(f); f.submit()")
    }

    private func finish() {
        print("crash-test: \(failures == 0 ? "ALL PASS" : "\(failures) FAILED")")
        let code: Int32 = failures == 0 ? 0 : 1
        DispatchQueue.main.async { exit(code) }
    }

    // MARK: Helpers

    static func pid(_ tab: Tab) -> pid_t {
        guard let wv = tab.liveWebView else { return 0 }
        return (wv.value(forKey: "_webProcessIdentifier") as? NSNumber)?.int32Value ?? 0
    }

    private func load(_ url: URL, in tab: Tab?, then: @escaping () -> Void) {
        guard let tab else { return finish() }
        waitLoad(tab, then: then)
        tab.load(url)
    }

    /// Next finished (or failed) load in `tab`.
    private func waitLoad(_ tab: Tab, then: @escaping () -> Void) {
        var done = false
        controller.onFinishLoad = { [weak self] loaded in
            guard !done, loaded === tab else { return }
            done = true
            self?.controller.onFinishLoad = nil
            self?.after(0.5, then)
        }
    }

    private func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }
}
