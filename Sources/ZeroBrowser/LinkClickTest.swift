import AppKit
import BrowserCore
import WebKit

/// `ZeroBrowser --linkclick-test out.png http://127.0.0.1:8812/index.html`
/// (serve Tests/LinkClickPages on 8812).
///
/// Real mouse events on page links: ⌘-click opens a background tab right
/// after this one, a second ⌘-click goes after the first (click order),
/// ⌘⇧-click opens a tab and switches to it, a target=_blank link ⌘-clicked
/// stays behind, a middle click opens a background tab; a page script's
/// synthetic ⌘-click and a plain click load in the tab as usual. The new
/// tabs are the page's own noopener opens (no opener, the page as
/// Referer). PASS/FAIL per check, exit 0 only if all pass.
final class LinkClickTest {
    let controller: BrowserWindowController
    let output: URL
    let page: URL
    private var failures = 0
    private var origin: String { "http://\(page.host!):\(page.port!)" }

    init(controller: BrowserWindowController, output: URL, page: URL) {
        self.controller = controller
        self.output = output
        self.page = page
    }

    private func check(_ ok: Bool, _ name: String) {
        print("linkclick-test: \(ok ? "PASS" : "FAIL") \(name)")
        if !ok { failures += 1 }
    }

    func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        after(90) { [weak self] in print("linkclick-test: FAIL timed out"); self?.failures += 1; self?.finish() }
        waitReady { [self] in
            openIndex { [self] in commandClick() }
        }
    }

    private var index: Tab? { controller.tabs.first { $0.committedURL?.path == "/index.html" } }
    private func tab(_ n: Int) -> Tab? { controller.tabs.first { $0.committedURL?.query == "n=\(n)" } }
    private func position(_ t: Tab?) -> Int? { t.flatMap { t in controller.tabs.firstIndex { $0 === t } } }

    // 1. ⌘-click: a background tab right after this one; 2. another, after it.
    private func commandClick() {
        let before = controller.tabs.count
        click("a1", flags: .command)
        waitFor({ [self] in tab(1) }) { [self] t in
            check(controller.tabs.count == before + 1, "⌘-click: one new tab")
            check(controller.current === index, "⌘-click: this tab stays in front")
            check(position(t) == position(index).map { $0 + 1 }, "⌘-click: the new tab is right after this one")
            check(index?.committedURL?.path == "/index.html", "⌘-click: this tab didn't navigate")
            pageInfo(t) { [self] opener, ref in
                check(opener == "no opener", "⌘-click: the new page has no opener: \(opener)")
                check(ref == origin + "/index.html", "⌘-click: the link's page is the Referer, as for a click: \(ref)")
                // Quick second ⌘-click (well under the pop-up gate's 1 s).
                click("a2", flags: .command)
                waitFor({ [self] in tab(2) }) { [self] t2 in
                    check(controller.tabs.count == before + 2, "second ⌘-click 0.4 s later: another tab")
                    check(position(t2) == position(t).map { $0 + 1 }, "second ⌘-click: after the first (click order)")
                    check(controller.current === index, "second ⌘-click: still in front")
                    commandShiftClick()
                }
            }
        }
    }

    // 3. ⌘⇧-click: a tab you switch to.
    private func commandShiftClick() {
        click("a3", flags: [.command, .shift])
        waitFor({ [self] in tab(3) }) { [self] t in
            check(t != nil && controller.current === t, "⌘⇧-click: the new tab is in front")
            if let index { controller.select(index) }
            after(0.5) { [self] in blankLink() }
        }
    }

    // 4. target=_blank, ⌘-clicked: stays behind.
    private func blankLink() {
        click("blank", flags: .command)
        waitFor({ [self] in tab(4) }) { [self] t in
            check(t != nil, "⌘-click on target=_blank: a new tab")
            check(controller.current === index, "⌘-click on target=_blank: this tab stays in front")
            middleClick()
        }
    }

    // 5. Middle click.
    private func middleClick() {
        let before = controller.tabs.count
        click("mid", flags: [], middle: true)
        waitFor({ [self] in tab(5) }) { [self] t in
            check(t != nil && controller.tabs.count == before + 1,
                  "middle click: a new tab (tabs \(controller.tabs.count - before) more, front: \(controller.current?.committedURL?.absoluteString ?? "nil"))")
            check(controller.current === index, "middle click: this tab stays in front")
            SelfTest.writeWindowPNG(of: controller, to: output) { [self] _ in
                print("linkclick-test: wrote \(output.path)")
                syntheticClick()
            }
        }
    }

    // 6. A page script's ⌘-click: not the user's, so the page's own navigation.
    private func syntheticClick() {
        let before = controller.tabs.count
        controller.current?.liveWebView?.evaluateJavaScript(
            "document.getElementById('fake').dispatchEvent(new MouseEvent('click', {bubbles: true, cancelable: true, metaKey: true}))") { _, _ in }
        after(2) { [self] in
            check(controller.tabs.count == before, "a script's ⌘-click: no new tab (\(controller.tabs.count - before) opened)")
            if let t = tab(6) { check(t === controller.current || !controller.tabs.contains { $0 === t }, "a script's ⌘-click: not a background tab") }
            noReferrer()
        }
    }

    // 6b. rel=noreferrer: the new tab gets no Referer either.
    private func noReferrer() {
        openIndex { [self] in
            click("noref", flags: .command)
            waitFor({ [self] in tab(8) }) { [self] t in
                check(t != nil, "⌘-click on rel=noreferrer: a new tab")
                pageInfo(t) { [self] _, ref in
                    check(ref == "", "⌘-click on rel=noreferrer: no Referer: \(ref)")
                    bomb("bomb", "b") { [self] in bomb("bomb2", "c") { [self] in plainClick() } }
                }
            }
        }
    }

    // 6c. One real click whose handler fires five synthetic ⌘-clicks: at
    // most one tab (they share the click's gesture), not five.
    private func bomb(_ button: String, _ prefix: String, then: @escaping () -> Void) {
        openIndex { [self] in
            let before = controller.tabs.count
            click(button, flags: [])
            after(2.5) { [self] in
                let opened = controller.tabs.filter { $0.committedURL?.query?.hasPrefix("n=\(prefix)") == true || ($0.liveWebView?.url?.query?.hasPrefix("n=\(prefix)") == true) }
                check(controller.tabs.count - before <= 1, "real click + 5 synthetic ⌘-clicks (\(button)): at most one new tab (\(controller.tabs.count - before) opened, \(opened.count) at n=\(prefix)…)")
                then()
            }
        }
    }

    // 7. A plain click: this tab.
    private func plainClick() {
        openIndex { [self] in
            let before = controller.tabs.count
            click("plain", flags: [])
            waitFor({ [self] in controller.current?.committedURL?.query == "n=7" ? controller.current : nil }) { [self] t in
                check(t != nil && controller.tabs.count == before, "plain click: loads in this tab")
                finish()
            }
        }
    }

    // MARK: helpers

    private func waitReady(_ then: @escaping () -> Void) {
        if ContentBlocker.shared.isReady { return then() }
        after(0.2) { [self] in waitReady(then) }
    }

    private func openIndex(_ then: @escaping () -> Void) {
        var done = false
        controller.onFinishLoad = { [weak self] tab in
            guard !done, tab.committedURL?.path == "/index.html" else { return }
            done = true
            self?.controller.onFinishLoad = nil
            self?.after(0.5) { then() }
        }
        controller.open(URL(string: origin + "/index.html")!, typed: true)
    }

    /// A real click on the element, straight to the web view (WebKit sees a
    /// user gesture with these modifier flags).
    private func click(_ id: String, flags: NSEvent.ModifierFlags, middle: Bool = false) {
        guard let wv = controller.current?.liveWebView, let window = controller.window else { return }
        let js = "(() => { const r = document.getElementById('\(id)').getBoundingClientRect(); return [r.x + Math.min(20, r.width / 2), r.y + r.height / 2]; })()"
        wv.evaluateJavaScript(js) { r, _ in
            guard let p = r as? [Double], p.count == 2 else { print("linkclick-test: no element \(id)"); return }
            let loc = wv.convert(NSPoint(x: p[0], y: wv.isFlipped ? p[1] : wv.bounds.height - p[1]), to: nil)
            if middle {
                // NSEvent.mouseEvent can't set the button: a CGEvent with the
                // center button. NSEvent(cgEvent:) has no window, so its
                // location is taken as window coordinates: put it there.
                let screen = loc
                let h = NSScreen.screens.first?.frame.height ?? 0
                for type in [CGEventType.otherMouseDown, .otherMouseUp] {
                    guard let cg = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: CGPoint(x: screen.x, y: h - screen.y),
                                           mouseButton: .center) else { continue }
                    cg.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(window.windowNumber))
                    cg.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(window.windowNumber))
                    guard let e = NSEvent(cgEvent: cg) else { continue }
                    if type == .otherMouseDown { wv.otherMouseDown(with: e) } else { wv.otherMouseUp(with: e) }
                }
                return
            }
            let types: [NSEvent.EventType] = [.leftMouseDown, .leftMouseUp]
            for type in types {
                let down = type == .leftMouseDown || type == .otherMouseDown
                if let e = NSEvent.mouseEvent(with: type, location: loc, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                              pressure: down ? 1 : 0) {
                    switch type {
                    case .leftMouseDown: wv.mouseDown(with: e)
                    case .leftMouseUp: wv.mouseUp(with: e)
                    case .otherMouseDown: wv.otherMouseDown(with: e)
                    default: wv.otherMouseUp(with: e)
                    }
                }
            }
        }
    }

    private func pageInfo(_ tab: Tab?, then: @escaping (String, String) -> Void) {
        guard let wv = tab?.liveWebView else { return then("?", "?") }
        wv.evaluateJavaScript("[document.getElementById('opener').textContent, document.referrer]") { v, _ in
            let a = v as? [String] ?? []
            then(a.first ?? "?", a.count > 1 ? a[1] : "?")
        }
    }

    private func waitFor(_ probe: @escaping () -> Tab?, tries: Int = 50, then: @escaping (Tab?) -> Void) {
        if let t = probe(), t.liveWebView?.isLoading == false { return after(0.4) { then(t) } }
        guard tries > 0 else { return then(probe()) }
        after(0.1) { [self] in waitFor(probe, tries: tries - 1, then: then) }
    }

    private func finish() {
        print("linkclick-test: \(failures == 0 ? "ALL PASS" : "\(failures) FAILED")")
        let code: Int32 = failures == 0 ? 0 : 1
        DispatchQueue.main.async { exit(code) }
    }

    private func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }
}
