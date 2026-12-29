import AppKit
import WebKit

/// `ZeroBrowser --form-test out.png http://127.0.0.1:PORT/index.html`
/// (serve Tests/FormPages with scripts/serve-test-pages.py, which answers a
/// POST with a page counting the POSTs that reached its path; each run posts
/// to its own path). Checks that a form result is never sent again without
/// the user's "Send Again": ⌘R asks with a native sheet (Return and Escape
/// cancel), Send Again re-sends once, the page's own `location.reload()`
/// sends nothing, a page's `history.back()` to a form result asks at most
/// once, the user's Back never re-sends silently, and closing the tab under
/// the question cancels it. Writes PNGs of the window and of the sheet.
/// PASS/FAIL per check, exit 0 only if all pass.
final class FormTest {
    let controller: BrowserWindowController
    let output: URL
    let page: URL
    /// This run's form address: the server's count starts at 0 for it.
    private let path = "/result-\(UUID().uuidString)"
    private var failures = 0

    init(controller: BrowserWindowController, output: URL, page: URL) {
        self.controller = controller
        self.output = output
        self.page = TestPages.fresh(page)
    }

    private func check(_ ok: Bool, _ name: String) {
        print("form-test: \(ok ? "PASS" : "FAIL") \(name)")
        if !ok { failures += 1 }
    }

    private var tab: Tab? { controller.current }
    private var sheet: NSWindow? { controller.window?.attachedSheet }
    private var alert: NSAlert? { controller.resubmitAlertForTest }
    private var onResult: Bool { tab?.liveWebView?.url?.path == path && tab?.committedWasPost == true }

    func run() {
        after(100) { [weak self] in print("form-test: FAIL timed out"); self?.failures += 1; self?.finish() }
        postInFront(to: path) { [self] n in
            check(n == 1 && onResult, "the form result is up, after 1 POST (got \(n))")
            askOnReload()
        }
    }

    /// ⌘R asks; Return is Cancel and nothing is sent.
    private func askOnReload() {
        controller.reload(nil)
        after(0.8) { [self] in
            guard let alert, let sheet, sheet === alert.window else { check(false, "⌘R on a form result asks first"); return finish() }
            check(true, "⌘R on a form result asks first")
            check(alert.messageText == "Send this form to 127.0.0.1 again?", "the question names the site (\(alert.messageText))")
            check(alert.buttons.count == 2 && alert.buttons[1].title == "Cancel" && alert.buttons[1].keyEquivalent == "\r"
                  && alert.buttons[0].title == "Send Again" && alert.buttons[0].keyEquivalent.isEmpty && alert.buttons[0].hasDestructiveAction,
                  "Return is Cancel; Send Again is destructive with no key")
            shoot(sheet) { [self] in
                press("\r", 36, sheet)
                after(0.8) { [self] in
                    check(self.sheet == nil, "Return closes the question")
                    check(tab?.liveWebView?.isLoading == false, "after Cancel nothing is loading")
                    count { [self] n in
                        check(n == 1 && onResult, "Cancel: the form was not sent again, the result stays (got \(n))")
                        escapeCancels()
                    }
                }
            }
        }
    }

    private func escapeCancels() {
        controller.reload(nil)
        after(0.8) { [self] in
            guard let sheet else { check(false, "⌘R asks again after a Cancel (the user's own reload always asks)"); return finish() }
            check(true, "⌘R asks again after a Cancel (the user's own reload always asks)")
            press("\u{1b}", 53, sheet)
            after(0.8) { [self] in
                check(self.sheet == nil, "Escape closes the question")
                count { [self] n in
                    check(n == 1 && onResult, "Escape: not sent (got \(n))")
                    originAsks()
                }
            }
        }
    }

    /// ⌥⌘R (Reload Page From Origin), pressed as a key: asks like ⌘R. The
    /// key goes through the app's key monitor, before the page could take it.
    private func originAsks() {
        let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command, .option], timestamp: ProcessInfo.processInfo.systemUptime,
                                 windowNumber: controller.window?.windowNumber ?? 0, context: nil,
                                 characters: "®", charactersIgnoringModifiers: "r", isARepeat: false, keyCode: 15)
        if let e, !AppDelegate.handleTabKey(e, in: controller) { check(false, "⌥⌘R is taken before the page"); return finish() }
        after(0.8) { [self] in
            guard let sheet else { check(false, "⌥⌘R (Reload Page From Origin) asks too"); return finish() }
            check(true, "⌥⌘R (Reload Page From Origin) asks too")
            press("\u{1b}", 53, sheet)
            after(0.8) { [self] in
                count { [self] n in
                    check(sheet.isVisible == false && n == 1 && onResult, "Escape: not sent (got \(n))")
                    sendAgain()
                }
            }
        }
    }

    /// Send Again sends the form exactly once more.
    private func sendAgain() {
        controller.reload(nil)
        after(0.8) { [self] in
            guard let sheet else { check(false, "asks before Send Again"); return finish() }
            waitLoad { [self] in
                count { [self] n in
                    check(n == 2 && onResult, "Send Again: sent once more (got \(n))")
                    pageReload()
                }
            }
            // The real button (not a return code): proves it is wired to sending.
            if let b = alert?.buttons.first(where: { $0.title == "Send Again" }), sheet === alert?.window { b.performClick(nil) }
        }
    }

    /// The page's own location.reload(): WebKit loads the address without
    /// the form (a GET). No question, nothing re-sent.
    private func pageReload() {
        tab?.liveWebView?.evaluateJavaScript("location.reload(); 0")
        after(1.5) { [self] in
            check(sheet == nil, "the page's location.reload() raises no question")
            check(tab?.committedWasPost == false, "it loaded the address without the form")
            // Proof on the server: the next real POST is number 3.
            postInFront(to: path) { [self] n in
                check(n == 3 && onResult, "location.reload() sent no form (next POST is number \(n))")
                back()
            }
        }
    }

    /// Back to a form result: shown from cache or asked, never re-sent
    /// silently. A page's history.back() asks at most once; the user's Back
    /// always asks.
    private func back() {
        waitLoad { [self] in
            check(tab?.liveWebView?.url?.path == "/other.html", "a link from the result opens another page")
            tab?.liveWebView?.evaluateJavaScript("history.back(); 0")
            after(1.5) { [self] in
                guard let s = sheet else {
                    // WebKit kept the result in its back/forward cache: the
                    // checks below would not run. Treated as a failure so the
                    // suite can't pass without them.
                    count { [self] n in
                        check(false, "the page's history.back() to a form result asks (it came from cache instead, POST count \(n))")
                        finish()
                    }
                    return
                }
                check(true, "the page's history.back() to a form result asks")
                press("\u{1b}", 53, s)
                after(0.8) { [self] in
                    check(tab?.liveWebView?.url?.path == "/other.html", "Cancel: still on the other page")
                    tab?.liveWebView?.evaluateJavaScript("history.back(); setTimeout(() => history.back(), 300); 0")
                    after(1.5) { [self] in
                        check(sheet == nil && tab?.liveWebView?.url?.path == "/other.html",
                              "after Cancel, the page's history.back() is refused without asking")
                        controller.goBack(nil)
                        after(1.0) { [self] in
                            check(sheet != nil, "the user's Back still asks")
                            if let s = sheet { press("\u{1b}", 53, s) }
                            after(0.8) { [self] in
                                check(tab?.liveWebView?.url?.path == "/other.html", "Cancel on Back: still on the other page")
                                check(tab?.liveWebView?.backForwardList.currentItem?.url.path == "/other.html"
                                      && tab?.liveWebView?.canGoBack == true, "the back/forward list still stands on the other page")
                                pageLoop()
                            }
                        }
                    }
                }
            }
        }
        tab?.liveWebView?.evaluateJavaScript("document.getElementById('other').click(); 0")
    }

    /// A page that sends a new form of its own and goes back again can't
    /// bring the question back (its one question is used up).
    private func pageLoop() {
        waitLoad { [self] in
            count { [self] n in
                check(n == 4 && onResult, "the page posts a form of its own (POST \(n))")
                waitLoad { [self] in
                    tab?.liveWebView?.evaluateJavaScript("history.back(); 0")
                    after(1.5) { [self] in
                        check(sheet == nil && tab?.liveWebView?.url?.path == "/other.html",
                              "its history.back() after that is refused without asking (no loop)")
                        // Proof on the server: the Back cancels sent nothing.
                        postInFront(to: path) { [self] n in
                            check(n == 5 && onResult, "nothing re-sent by the refused Backs (next POST is number \(n))")
                            navigateWhileAsking()
                        }
                    }
                }
                tab?.liveWebView?.evaluateJavaScript("document.getElementById('other').click(); 0")
            }
        }
        tab?.liveWebView?.evaluateJavaScript(
            "const f = document.createElement('form'); f.method = 'post'; f.action = '\(path)'; document.body.append(f); f.submit(); 0")
    }

    /// The page navigates away while the question is up: the question goes.
    private func navigateWhileAsking() {
        controller.reload(nil)
        after(0.8) { [self] in
            check(sheet != nil, "⌘R asks (before the page moves on)")
            waitLoad { [self] in
                after(0.3) { [self] in
                    check(sheet == nil && tab?.pendingResubmit == nil, "the page's own navigation takes the question away")
                    check(tab?.liveWebView?.url?.path == "/other.html", "the page went where it navigated")
                    postInFront(to: path) { [self] n in
                        check(n == 6, "nothing was re-sent (next POST is number \(n))")
                        crashWhileAsking()
                    }
                }
            }
            tab?.liveWebView?.evaluateJavaScript("setTimeout(() => location.href = '/other.html', 0); 0")
        }
    }

    /// The page's process dies while the question is up: the question goes
    /// (the page it asked about is gone), the crash panel shows.
    private func crashWhileAsking() {
        controller.reload(nil)
        after(0.8) { [self] in
            guard let t = tab else { return finish() }
            check(sheet != nil, "⌘R asks (before the page crashes)")
            let pid = CrashTest.pid(t)
            guard pid > 0 else { check(false, "the page's process id"); return finish() } // kill(0) would hit our own group
            kill(pid, SIGKILL)
            after(1.5) { [self] in
                check(sheet == nil && t.pendingResubmit == nil && !t.resubmitGate.asking, "a crash takes the question away")
                check(t.crashNotice != nil, "the crash panel shows instead (a form result is never reloaded by itself)")
                closeWhileAsking()
            }
        }
    }

    /// A tab closed under the question: the sheet goes, nothing is sent,
    /// WebKit gets its answer (no exception for an unanswered decision).
    private func closeWhileAsking() {
        let second = path + "-2"
        controller.newTab(nil)
        after(0.5) { [self] in
            guard let t = tab else { return finish() }
            postInFront(to: second) { [self] n in
                check(n == 1, "a second tab sends its own form once (got \(n))")
                switchWhileAsking(t) { [self] in
                    askThenClose(t, second)
                }
            }
        }
    }

    /// Another tab shown while the question is up: the question goes (Send
    /// Again would re-post a page in the background); nothing is sent.
    private func switchWhileAsking(_ t: Tab, then: @escaping () -> Void) {
        controller.reload(nil)
        after(0.8) { [self] in
            check(sheet != nil && t.pendingResubmit != nil, "the second tab's ⌘R asks")
            guard let first = controller.tabs.first(where: { $0 !== t }) else { return finish() }
            controller.select(first) // a tab shortcut or a popup tab can do this
            after(0.8) { [self] in
                check(sheet == nil && t.pendingResubmit == nil && !t.resubmitGate.asking, "showing another tab takes the question away")
                controller.select(t)
                after(0.5) { [self] in
                    count { [self] n in
                        check(n == 1 && t.committedWasPost, "nothing was re-sent (still POST \(n))")
                        then()
                    }
                }
            }
        }
    }

    private func askThenClose(_ t: Tab, _ second: String) {
        controller.reload(nil)
        after(0.8) { [self] in
            check(sheet != nil && t.pendingResubmit != nil, "its ⌘R asks")
            controller.close(t)
            after(0.8) { [self] in
                check(sheet == nil, "closing the tab takes its question away")
                check(t.pendingResubmit == nil && !t.resubmitGate.asking, "the waiting decision was answered (cancel)")
                // A fresh POST to the same address counts 2: the
                // reload under the closed question sent nothing.
                controller.newTab(nil)
                after(0.5) { [self] in
                    postInFront(to: second) { [self] n in
                        check(n == 2, "nothing was sent by the closed tab (next POST is number \(n))")
                        SelfTest.writeWindowPNG(of: controller, to: output) { [self] error in
                            if error == nil { print("form-test: wrote \(output.path)") }
                            finish()
                        }
                    }
                }
            }
        }
    }

    private func finish() {
        print("form-test: \(failures == 0 ? "ALL PASS" : "\(failures) FAILED")")
        let code: Int32 = failures == 0 ? 0 : 1
        DispatchQueue.main.async { exit(code) }
    }

    // MARK: Helpers

    /// Opens the form page in the front tab and sends it to `path`; hands
    /// back the POST count the result shows.
    private func postInFront(to path: String, then: @escaping (Int) -> Void) {
        waitLoad { [self] in
            waitLoad { [self] in count(then) }
            tab?.liveWebView?.evaluateJavaScript("const f = document.getElementById('f'); f.action = '\(path)'; f.submit(); 0")
        }
        controller.open(page, typed: true)
    }

    /// The POST count the result page shows (-1 if none).
    private func count(_ then: @escaping (Int) -> Void) {
        guard let wv = tab?.liveWebView else { return then(-1) }
        wv.evaluateJavaScript("document.getElementById('n')?.textContent ?? ''") { v, _ in
            then(Int((v as? String) ?? "") ?? -1)
        }
    }

    /// A key press through the app's event queue (local monitors see it).
    private func press(_ chars: String, _ code: UInt16, _ window: NSWindow) {
        window.makeKey()
        if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                    context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code) {
            NSApp.postEvent(e, atStart: false)
        }
    }

    private func shoot(_ sheet: NSWindow, then: @escaping () -> Void) {
        let url = URL(fileURLWithPath: output.deletingPathExtension().path + "-sheet.png")
        if WindowShot.write(sheet, to: url) { print("form-test: wrote \(url.path)") }
        let win = URL(fileURLWithPath: output.deletingPathExtension().path + "-asking.png")
        SelfTest.writeWindowPNG(of: controller, to: win) { error in
            if error == nil { print("form-test: wrote \(win.path)") }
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
