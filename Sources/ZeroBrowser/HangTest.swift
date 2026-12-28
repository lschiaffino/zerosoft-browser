import AppKit
import AgentCore
import BrowserCore
import WebKit

/// `ZeroBrowser --hang-test out.png http://127.0.0.1:PORT/index.html`
/// (serve Tests/HangPages with `scripts/serve-test-pages.py DIR PORT`). Freezes the page
/// for real (`for (;;) {}` from a click) and checks what the user gets: the
/// "isn't responding" bar after WebKit's ~3 s check, Wait (bar back after
/// UnresponsiveState.waitInterval), Stop Page (process ended, "You stopped
/// this page" panel, no automatic reload, not counted as a crash), the
/// panel's Reload, a page that recovers by itself (bar goes), ⌘R on a hung
/// page, and a popup sharing its opener's process (the bar says so and
/// both stop). Writes out.png (the bar) and out-stopped.png (the panel).
final class HangTest {
    let controller: BrowserWindowController
    let output: URL
    let page: URL
    private var failures = 0
    private var main: Tab?
    /// Taken before the freeze: a frozen page never answers a snapshot.
    private var pageImage: NSImage?

    init(controller: BrowserWindowController, output: URL, page: URL) {
        self.controller = controller
        self.output = output
        self.page = TestPages.fresh(page)
    }

    private func check(_ ok: Bool, _ name: String) {
        print("hang-test: \(ok ? "PASS" : "FAIL") \(name)")
        if !ok { failures += 1 }
    }

    func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        DispatchQueue.main.asyncAfter(deadline: .now() + 200) { [weak self] in
            print("hang-test: FAIL timed out"); self?.failures += 1; self?.finish()
        }
        main = controller.current
        guard let main else { return finish() }
        waitLoad(main) { [self] in
            check(!barShown, "no bar on a page that answers")
            main.liveWebView?.takeSnapshot(with: nil) { [self] image, _ in
                pageImage = image
                agentSwitchStep()
            }
        }
        main.load(page)
    }

    private var bar: UnresponsiveBar { controller.unresponsiveBar }
    private var barShown: Bool { bar.superview != nil }

    // MARK: Steps

    private var agent: AgentSidebar { controller.sidebar }

    /// The agent reads a busy page, the user switches tabs before it answers:
    /// that page's content must not be shown or planned against.
    private func agentSwitchStep() {
        click("short") { [self] in
            after(0.2) { [self] in
                agent.run(instruction: "summarize this page", completion: nil)
                controller.newTab(nil)
                after(2.5) { [self] in
                    check(agent.statusText == "page changed" && agent.outputText == AgentReadText.tabChanged,
                          "agent: an answer from the tab the user left is not used (\(agent.statusText))")
                    check(agent.lastSnapshot == nil && !agent.outputText.contains("Hang test"), "agent: nothing from that page shown or planned")
                    controller.closeTab(nil) // back to the page
                    after(0.5) { [self] in agentSupersedeStep() }
                }
            }
        }
    }

    /// A second read replaces the first: the first still tells its caller.
    /// Then the same tab goes to another address mid-read: not used either.
    private func agentSupersedeStep() {
        guard let tab = main, let other = URL(string: page.absoluteString + "?other") else { return finish() }
        click("short") { [self] in
            var first = false, second = false
            agent.run(instruction: nil) { first = true }
            agent.run(instruction: nil) { second = true }
            check(first && !second, "agent: a replaced read calls its completion at once")
            after(2.5) { [self] in
                check(second && agent.lastSnapshot != nil && agent.statusText.hasPrefix("127.0.0.1"), "agent: the newer read is used (\(agent.statusText))")
                click("short") { [self] in
                    agent.run(instruction: "click the first button", completion: nil)
                    tab.load(other)
                    after(3.0) { [self] in
                        check(agent.statusText == "page changed" && agent.lastSnapshot == nil,
                              "agent: same tab, another address mid-read: nothing kept to plan on (\(agent.statusText))")
                        waitLoad(tab) { [self] in agentTimeoutStep() }
                        tab.load(page)
                    }
                }
            }
        }
    }

    /// A page busy longer than the agent waits: it says so, and the late
    /// answer doesn't overwrite that.
    private func agentTimeoutStep() {
        click("slow") { [self] in
            after(0.2) { [self] in
                let t0 = Date()
                agent.run(instruction: nil, completion: nil)
                waitFor(AgentReadGate.timeout + 1.5, { self.agent.statusText == "page not responding" }) { [self] ok in
                    let waited = Date().timeIntervalSince(t0)
                    check(ok && waited >= AgentReadGate.timeout - 0.3, "agent: a busy page times out after \(String(format: "%.1f", waited)) s instead of hanging")
                    check(agent.outputText.hasPrefix("127.0.0.1 isn\u{2019}t responding"), "agent: says the site isn't responding")
                    after(2.0) { [self] in
                        check(agent.statusText == "page not responding" && agent.lastSnapshot == nil, "agent: the late answer is dropped")
                        hangStep()
                    }
                }
            }
        }
    }

    private func hangStep() {
        hang("hang") { [self] in
            check(barShown, "a frozen page shows the bar (WebKit's check)")
            check(bar.titleLabel.stringValue == "127.0.0.1 isn\u{2019}t responding", "bar names the site (\(bar.titleLabel.stringValue))")
            check(!bar.detailLabel.stringValue.contains("also stops"), "no other tab shares the process")
            check(bar.superview === controller.webContainer && bar.superview?.subviews.last === bar, "bar is native, above the page")
            check(controller.current?.liveWebView?.isLoading == false, "nothing loading meanwhile")
            SelfTest.writeWindowPNG(of: controller, to: output, webImage: pageImage) { [self] error in
                print("hang-test: wrote \(output.path) \(error.map { "\($0)" } ?? "")")
                var answered = false
                agent.run(instruction: "click the first button", completion: { answered = true })
                check(answered && agent.statusText == "page not responding", "agent: a page known to be frozen is refused at once, no plan")
                controller.toggleAgent(nil)
                after(0.4) { [self] in
                    let shot = URL(fileURLWithPath: output.deletingPathExtension().path + "-agent.png")
                    SelfTest.writeWindowPNG(of: controller, to: shot, webImage: pageImage) { [self] _ in
                        controller.toggleAgent(nil)
                        after(0.3) { [self] in waitStep() }
                    }
                }
            }
        }
    }

    private func waitStep() {
        controller.waitForUnresponsivePage(bar.waitButton)
        check(!barShown, "Wait hides the bar")
        after(UnresponsiveState.waitInterval + 0.6) { [self] in
            check(barShown, "and it comes back if the page is still frozen")
            stopStep()
        }
    }

    private func stopStep() {
        guard let tab = main else { return finish() }
        let pid = Self.pid(tab)
        let crashesBefore = tab.crashRecovery.total
        controller.stopUnresponsivePage(bar.stopButton)
        after(2.5) { [self] in
            check(pid > 0 && kill(pid, 0) != 0, "Stop Page ended the page's process (\(pid))")
            check(!barShown, "bar gone")
            check(controller.crashPanel.superview != nil && controller.crashPanel.titleLabel.stringValue == "You stopped this page", "panel says the user stopped it")
            check(controller.crashPanel.detailLabel.stringValue.hasPrefix("127.0.0.1"), "panel names the site")
            check(Self.pid(tab) == 0, "no automatic reload (it would hang again)")
            check(tab.crashRecovery.total == crashesBefore, "not counted as a crash")
            check(tab.displayTitle == "Hang test" && controller.addressBarText == page.absoluteString, "title and address kept")
            let shot = URL(fileURLWithPath: output.deletingPathExtension().path + "-stopped.png")
            SelfTest.writeWindowPNG(of: controller, to: shot, webImage: pageImage) { [self] _ in
                waitLoad(tab) { [self] in
                    check(Self.pid(tab) > 0 && Self.pid(tab) != pid, "panel's Reload loads it in a new process")
                    check(controller.crashPanel.superview == nil && !barShown, "no panel, no bar")
                    recoverStep()
                }
                controller.reloadCrashedPage(nil)
            }
        }
    }

    /// A page busy for 6 s: the bar shows, then goes by itself when it answers.
    private func recoverStep() {
        guard let tab = main else { return finish() }
        let pid = Self.pid(tab)
        hang("slow") { [self] in
            check(barShown, "a busy page shows the bar")
            waitFor(10, { !self.barShown }) { [self] ok in
                check(ok, "the bar goes when the page answers again")
                check(Self.pid(tab) == pid && controller.crashPanel.superview == nil, "nothing stopped")
                backgroundStep()
            }
        }
    }

    /// A page that froze while its tab was in the background: switching to it
    /// shows the bar without a click (our probe), and the bar goes when the
    /// page answers again. No input is sent to the page in this step.
    private func backgroundStep() {
        guard let a = main else { return finish() }
        var c = URLComponents(url: page, resolvingAgainstBaseURL: false)!
        c.query = "other"
        let b = controller.addTab(url: c.url)
        waitLoad(b) { [self] in
            check(controller.current === b && !barShown, "another tab in front, no bar")
            // Busy for 7 s, starting just after this script returns.
            a.liveWebView?.evaluateJavaScript("setTimeout(() => hang(7000), 200); 0") { [self] _, _ in
                after(1.5) { [self] in
                    let start = Date()
                    controller.select(a)
                    waitFor(6, { self.barShown }) { [self] ok in
                        let t = Date().timeIntervalSince(start)
                        check(ok && t >= UnresponsiveState.probeTimeout - 0.3,
                              "a tab frozen in the background shows the bar without a click (after \(String(format: "%.1f", t)) s)")
                        check(a.unresponsive.fromProbe, "raised by the probe, not by WebKit's own check")
                        check(bar.titleLabel.stringValue == "127.0.0.1 isn\u{2019}t responding", "bar names the site")
                        waitFor(10, { !self.barShown }) { [self] ok in
                            check(ok, "the bar goes when the background page answers again")
                            check(a.crashNotice == nil && Self.pid(a) > 0, "nothing stopped")
                            // A page that answers: switching to it shows nothing.
                            controller.select(b)
                            controller.select(a)
                            after(UnresponsiveState.probeTimeout + 0.8) { [self] in
                                check(!barShown, "switching to a page that answers shows no bar")
                                controller.close(b)
                                after(0.5) { [self] in dialogStep() }
                            }
                        }
                    }
                }
            }
        }
    }

    /// A page waiting on its alert (e.g. one it shows when its tab comes to
    /// the front) is waiting for you, not hung: the probe must not put the
    /// bar under the dialog. (Headless, pages never see visibilitychange, so
    /// the alert is opened first and the select-time probe is sent directly.)
    private func dialogStep() {
        guard let a = main else { return finish() }
        var c = URLComponents(url: page, resolvingAgainstBaseURL: false)!
        c.query = "alert"
        let d = controller.addTab(url: c.url)
        waitLoad(d) { [self] in
            d.liveWebView?.evaluateJavaScript("setTimeout(() => alert('Still there?'), 0); 0") { _, _ in }
            after(0.8) { [self] in
                controller.probeResponsiveness(d)
                after(UnresponsiveState.probeTimeout + 1) { [self] in
                    check(controller.pageDialog?.tab === d, "control: the page's alert is up")
                    check(!barShown && !d.unresponsive.isUnresponsive, "no bar while the page waits on its dialog")
                    controller.close(d)
                    // Selecting `a` probes it: let that probe finish, so the
                    // next step's bar comes from WebKit's own check.
                    after(UnresponsiveState.probeTimeout + 0.5) { [self] in
                        if controller.current !== a { controller.select(a) }
                        after(UnresponsiveState.probeTimeout + 0.5) { [self] in reloadStep() }
                    }
                }
            }
        }
    }

    /// ⌘R on a frozen page: WebKit alone never finishes it; we stop and reload.
    private func reloadStep() {
        guard let tab = main else { return finish() }
        let pid = Self.pid(tab)
        hang("hang") { [self] in
            waitLoad(tab) { [self] in
                check(Self.pid(tab) > 0 && Self.pid(tab) != pid && kill(pid, 0) != 0, "⌘R on a frozen page reloads it in a new process")
                check(controller.crashPanel.superview == nil && !barShown, "and shows the page, no panel")
                popupStep()
            }
            controller.reload(nil)
        }
    }

    /// A window.open popup runs in its opener's process: stopping one stops both.
    private func popupStep() {
        guard let opener = main else { return finish() }
        click("popup") { [self] in
            after(1.5) { [self] in
                guard controller.tabs.count == 2, let popup = controller.tabs.first(where: { $0 !== opener }) else {
                    check(false, "popup opened (tabs: \(controller.tabs.count))"); return finish()
                }
                if controller.current !== popup { controller.select(popup) }
                let shared = Self.pid(popup) == Self.pid(opener) && Self.pid(popup) > 0
                print("hang-test: popup pid \(Self.pid(popup)), opener pid \(Self.pid(opener))")
                check(shared, "popup shares its opener's process (WebKit behavior this test relies on)")
                guard shared else { return finish() }
                after(0.8) { [self] in
                    hang("hang") { [self] in
                        check(bar.detailLabel.stringValue.hasSuffix("also stops 1 other tab: 127.0.0.1."), "bar names the opener that stops too (\(bar.detailLabel.stringValue))")
                        // ⌘R after Wait must not silently stop the opener too.
                        let pid = Self.pid(popup)
                        controller.waitForUnresponsivePage(nil)
                        controller.reload(nil)
                        after(1.0) { [self] in
                            check(barShown && kill(pid, 0) == 0, "⌘R with a shared process brings the bar back, stops nothing")
                            controller.stopUnresponsivePage(bar.stopButton)
                            after(2.5) { [self] in
                                check(popup.crashNotice == .stopped && opener.crashNotice == .stopped, "both show the stopped panel")
                                check(Self.pid(popup) == 0 && Self.pid(opener) == 0, "neither reloaded by itself")
                                controller.select(opener)
                                check(controller.crashPanel.superview != nil && controller.crashPanel.titleLabel.stringValue == "You stopped this page", "opener shows it when selected")
                                loadHangStep(spare: popup)
                            }
                        }
                    }
                }
            }
        }
    }

    /// A page that freezes while loading: Stop, and it must not come back
    /// by itself; Reload freezes it again, and closing the frozen tab ends
    /// its process (WebKit would keep the closed page's loop running).
    private func loadHangStep(spare: Tab) {
        guard let tab = main, let url = URL(string: page.absoluteString + "#load") else { return finish() }
        let crashes = tab.crashRecovery.total
        tab.load(url)
        after(1.0) { [self] in
            poke()
            waitFor(8, { self.barShown }) { [self] shown in
                check(shown, "a page frozen on load shows the bar")
                // The toolbar button is an X while loading: it must stop, not stop-and-reload.
                check(tab.liveWebView?.isLoading == true, "still loading (toolbar shows X)")
                controller.reload(controller.reloadButtonForTest)
                after(3.0) { [self] in
                    check(tab.crashNotice == .stopped && Self.pid(tab) == 0 && tab.crashRecovery.total == crashes,
                          "toolbar X on a page frozen on load: stopped panel, no reload, no crash counted")
                    controller.reloadCrashedPage(nil)
                    after(1.0) { [self] in
                        poke()
                        waitFor(8, { self.barShown }) { [self] shown in
                            let pid = Self.pid(tab)
                            check(shown && pid > 0, "Reload freezes it again (bar back)")
                            controller.closeTab(nil)
                            after(1.5) { [self] in
                                check(kill(pid, 0) != 0, "closing a frozen tab ends its process (\(pid))")
                                check(spare.crashNotice == .stopped && Self.pid(spare) == 0, "the other stopped tab wasn't reloaded by the close")
                                finish()
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: Helpers

    /// Clicks the button, then sends one more click (an input event starts
    /// WebKit's responsiveness check) and waits for the bar.
    private func hang(_ id: String, then: @escaping () -> Void) {
        click(id) { [self] in
            after(0.4) { [self] in
                poke()
                waitFor(8, { self.barShown }) { _ in then() }
            }
        }
    }

    private func poke() {
        guard let wv = controller.current?.liveWebView, let window = controller.window else { return }
        let loc = wv.convert(NSPoint(x: 600, y: 400), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let e = NSEvent.mouseEvent(with: type, location: loc, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                          windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                if type == .leftMouseDown { wv.mouseDown(with: e) } else { wv.mouseUp(with: e) }
            }
        }
    }

    /// Straight to the web view (this headless session never has a key window).
    private func click(_ id: String, then: @escaping () -> Void) {
        guard let wv = controller.current?.liveWebView, let window = controller.window else { return finish() }
        let js = "(() => { const r = document.getElementById('\(id)').getBoundingClientRect(); return [r.x + r.width / 2, r.y + r.height / 2]; })()"
        wv.evaluateJavaScript(js) { r, _ in
            guard let p = r as? [Double], p.count == 2 else { print("hang-test: no element \(id)"); return then() }
            let inView = NSPoint(x: p[0], y: wv.isFlipped ? p[1] : wv.bounds.height - p[1])
            let loc = wv.convert(inView, to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let e = NSEvent.mouseEvent(with: type, location: loc, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                              pressure: type == .leftMouseDown ? 1 : 0) {
                    if type == .leftMouseDown { wv.mouseDown(with: e) } else { wv.mouseUp(with: e) }
                }
            }
            then()
        }
    }

    private func waitFor(_ timeout: Double, _ cond: @escaping () -> Bool, then: @escaping (Bool) -> Void) {
        let end = Date().addingTimeInterval(timeout)
        func poll() {
            if cond() { return then(true) }
            if Date() > end { return then(false) }
            after(0.1, poll)
        }
        poll()
    }

    private func waitLoad(_ tab: Tab, then: @escaping () -> Void) {
        var done = false
        controller.onFinishLoad = { [weak self] loaded in
            guard !done, loaded === tab else { return }
            done = true
            self?.controller.onFinishLoad = nil
            self?.after(0.5, then)
        }
    }

    static func pid(_ tab: Tab) -> pid_t { Tab.processID(of: tab.liveWebView) ?? 0 }

    private func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }

    private func finish() {
        print("hang-test: \(failures == 0 ? "ALL PASS" : "\(failures) FAILED")")
        let code: Int32 = failures == 0 ? 0 : 1
        DispatchQueue.main.async { exit(code) }
    }
}
