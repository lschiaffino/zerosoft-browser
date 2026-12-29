import AppKit
import BrowserCore
import WebKit

/// `ZeroBrowser --reorder-test out.png http://127.0.0.1:PORT/other.html`
/// (serve Tests/PinPages, any page works). Reorders tabs and checks: Window
/// ▸ Move Tab Left / Right and ⌃⇧PageUp / PageDown move the tab in front
/// and are greyed out at the edge of its range (no wrapping); dragging a
/// tab along the strip moves it live (mouse events through the tab's own
/// tracking loop) and shows it; a tiny move is still a click; Escape puts
/// it back; the pinned block stays whole both ways; the session keeps the
/// new order. Then Move Tab to New Window (tab menu): the page keeps
/// running (its script state survives, no reload), the new window gets its
/// delegates (also after the tab sleeps and wakes), strip and title follow,
/// pin and mute stay; greyed out for a lone tab and in private windows.
/// Prints PASS/FAIL per check, exits 0 only if all pass.
final class ReorderTest {
    let controller: BrowserWindowController
    let output: URL
    let page: URL
    private var failures = 0
    private var keyNoted = false

    init(controller: BrowserWindowController, output: URL, page: URL) {
        self.controller = controller
        self.output = output
        self.page = page
    }

    private func check(_ ok: Bool, _ name: String) {
        print("reorder-test: \(ok ? "PASS" : "FAIL") \(name)")
        if !ok { failures += 1 }
    }

    private func url(_ n: Int) -> URL {
        var c = URLComponents(url: page, resolvingAgainstBaseURL: false)!
        c.queryItems = [URLQueryItem(name: "n", value: String(n))]
        return c.url!
    }

    private func n(_ t: Tab) -> Int {
        let q = t.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "n" }?.value }
        return q.flatMap(Int.init) ?? -1
    }

    private static let names = ["Zero", "Alpha", "Bravo", "Charlie", "Delta", "Echo"]
    private var order: [Int] { controller.tabs.map(n) }
    private func tab(_ number: Int) -> Tab? { controller.tabs.first { n($0) == number } }

    private func menuItem(_ title: String) -> NSMenuItem? {
        func find(_ m: NSMenu?) -> NSMenuItem? {
            for i in m?.items ?? [] {
                if i.title == title { return i }
                if let f = find(i.submenu) { return f }
            }
            return nil
        }
        return find(NSApp.mainMenu)
    }

    private func enabled(_ title: String) -> Bool { menuItem(title).map { controller.validateMenuItem($0) } ?? false }

    /// The menu item a ⌃⇧PageUp / PageDown key event resolves to, sent as AppKit would.
    private func press(_ key: Int, keyCode: UInt16) -> Bool {
        let chars = String(Character(UnicodeScalar(UInt16(key))!))
        guard let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.control, .shift, .function],
                                       timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: controller.window?.windowNumber ?? 0,
                                       context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: keyCode),
              let item = KeyTest.menuItem(for: e, in: NSApp.mainMenu), let action = item.action else { return false }
        // The real path when there is a key window; headless sessions have
        // none, so the same item is validated and sent as AppKit would.
        if NSApp.keyWindow === controller.window, NSApp.mainMenu?.performKeyEquivalent(with: e) == true { return true }
        if !keyNoted { keyNoted = true; print("reorder-test: no key window (headless); dispatching the menu item directly") }
        guard controller.validateMenuItem(item) else { NSSound.beep(); return true }
        return NSApp.sendAction(action, to: controller, from: item)
    }

    func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in
            print("reorder-test: FAIL timed out"); self?.failures += 1; self?.finish()
        }
        controller.open(url(0), typed: true)
        for i in 1...5 {
            controller.makeTab(selecting: false, restoring: Tab.Closed(index: i, url: url(i), title: Self.names[i], state: nil))
        }
        after(1.5) { [self] in keyboard() }
    }

    private func keyboard() {
        guard let t5 = tab(5), let t0 = tab(0) else { check(false, "six tabs"); return finish() }
        controller.setPinned(t5, true)
        check(order == [5, 0, 1, 2, 3, 4], "tab 5 pinned at the front (\(order))")
        controller.select(t0)
        check(menuItem("Move Tab Left")?.keyEquivalentModifierMask == [.control, .shift]
              && menuItem("Move Tab Right")?.keyEquivalent == String(Character(UnicodeScalar(UInt16(NSPageDownFunctionKey))!)),
              "Window ▸ Move Tab Left / Right, on ⌃⇧PageUp / ⌃⇧PageDown")
        check(!enabled("Move Tab Left") && enabled("Move Tab Right"), "the first unpinned tab can't move left into the pinned block")
        check(press(NSPageDownFunctionKey, keyCode: 121) && order == [5, 1, 0, 2, 3, 4], "⌃⇧PageDown moves it right (\(order))")
        check(controller.current === t0, "and it stays in front")
        check(press(NSPageUpFunctionKey, keyCode: 116) && order == [5, 0, 1, 2, 3, 4], "⌃⇧PageUp moves it back (\(order))")
        check(press(NSPageUpFunctionKey, keyCode: 116) && order == [5, 0, 1, 2, 3, 4], "again at the edge: nothing moves (\(order))")
        if let t4 = tab(4) { controller.select(t4) }
        check(enabled("Move Tab Left") && !enabled("Move Tab Right"), "the last tab can't move right (no wrapping)")
        controller.select(t5)
        check(!enabled("Move Tab Left") && !enabled("Move Tab Right"), "a lone pinned tab can't move either way")
        controller.select(t0)
        shoot(suffix: "-keys") { [self] in dragging() }
    }

    // MARK: Dragging

    private func button(_ t: Tab) -> TabButton? {
        controller.tabButtons.compactMap { $0 as? TabButton }.first { $0.tab === t }
    }

    private func mouse(_ type: NSEvent.EventType, x: CGFloat, y: CGFloat) -> NSEvent? {
        NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                           windowNumber: controller.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1,
                           pressure: type == .leftMouseUp ? 0 : 1)
    }

    /// Presses the tab's button, posts the moves (window x positions) and
    /// the release (or Escape), then runs the button's own mouseDown, which
    /// tracks them as it would a real drag.
    private func drag(_ t: Tab, through xs: [CGFloat], escape: Bool = false, thenThrough later: [CGFloat] = []) {
        guard let b = button(t), let w = controller.window else { check(false, "a button for the tab"); return }
        let r = b.convert(b.bounds, to: nil)
        let y = r.midY
        for x in xs { if let e = mouse(.leftMouseDragged, x: x, y: y) { NSApp.postEvent(e, atStart: false) } }
        if escape, let k = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: w.windowNumber, context: nil, characters: "\u{1b}",
                                           charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53) {
            NSApp.postEvent(k, atStart: false)
        }
        for x in later { if let e = mouse(.leftMouseDragged, x: x, y: y) { NSApp.postEvent(e, atStart: false) } }
        if let up = mouse(.leftMouseUp, x: (later + xs).last ?? r.midX, y: y) { NSApp.postEvent(up, atStart: false) }
        if let down = mouse(.leftMouseDown, x: r.midX, y: y) { b.mouseDown(with: down) }
    }

    private func midX(_ t: Tab) -> CGFloat {
        guard let b = button(t) else { return 0 }
        return b.convert(b.bounds, to: nil).midX
    }
    private func maxX(_ t: Tab) -> CGFloat {
        guard let b = button(t) else { return 0 }
        return b.convert(b.bounds, to: nil).maxX
    }

    private func dragging() {
        guard let t1 = tab(1), let t3 = tab(3), let t2 = tab(2), let t5 = tab(5), let t4 = tab(4) else { return finish() }
        controller.tabStripView.layoutSubtreeIfNeeded()
        // Tab 1 (third) dragged past tab 3's middle, in small steps.
        let start = midX(t1), target = midX(t3) + 4
        let steps = (1...8).map { start + (target - start) * CGFloat($0) / 8 }
        drag(t1, through: steps)
        check(order == [5, 0, 2, 3, 1, 4], "dragging a tab past its neighbours' middles moves it there (\(order))")
        check(controller.current === t1, "the dragged tab is shown (selected on mouse down, as in Safari)")
        if let data = try? SessionSnapshot(windows: [controller.sessionWindow()]).encoded(),
           let back = SessionSnapshot.decode(data)?.windows.first {
            let restored = BrowserWindowController(initialURL: nil, restoring: back)
            check(restored.tabs.map(n) == [5, 0, 2, 3, 1, 4] && restored.tabs.map(\.isPinned) == [true] + Array(repeating: false, count: 5),
                  "a window restored from the session file has the new order (\(restored.tabs.map(n)))")
            restored.tabs.forEach { restored.close($0, remember: false) }
        } else { check(false, "session round trip") }
        // A tiny wobble is a click: selects, doesn't move (the threshold itself: TabReorderTests).
        let x2 = midX(t2)
        drag(t2, through: [x2 + 1, x2 + 2, x2 + 1])
        check(order == [5, 0, 2, 3, 1, 4] && controller.current === t2, "a 2-point wobble is a click: tab shown, order kept (\(order))")
        // Escape mid-drag puts it back, and the rest of that drag does nothing.
        let movesBefore = controller.tabDragMovesForTest
        drag(t4, through: [midX(t4) - 20, midX(t2) - 10], escape: true, thenThrough: [midX(t2) - 20, 1])
        check(controller.tabDragMovesForTest > movesBefore, "the drag moved the tab before Escape")
        check(order == [5, 0, 2, 3, 1, 4], "Escape during a drag puts the tab back, moves after it are ignored (\(order))")
        // An unpinned tab dragged to the far left stops after the pinned block.
        drag(t4, through: [midX(t4) - 10, 1, -40])
        check(order == [5, 4, 0, 2, 3, 1], "an unpinned tab can't be dragged into the pinned block (\(order))")
        if let t0 = tab(0) { controller.setPinned(t0, true) }
        check(order == [5, 0, 4, 2, 3, 1], "pinning a second tab (\(order))")
        // A pinned tab dragged far right moves past the other pinned tab and stops there.
        drag(t5, through: [midX(t5) + 10, maxX(t3) + 50])
        check(order == [0, 5, 4, 2, 3, 1] && controller.tabs.prefix(2).allSatisfy(\.isPinned),
              "a pinned tab moves within the block but can't be dragged out of it (\(order))")
        controller.select(t1)
        shoot(suffix: "-dragged") { [self] in moving() }
    }

    // MARK: Move Tab to New Window

    private func menu(_ t: Tab, _ title: String, in w: BrowserWindowController? = nil) -> NSMenuItem? {
        (w ?? controller).tabMenu(for: t).items.first { $0.title == title }
    }

    private func moving() {
        guard let t1 = tab(1) else { return finish() }
        controller.select(t1)
        load(url(1)) { [self] in
            t1.liveWebView?.evaluateJavaScript("window.zsMark = 42; document.title = 'Moved page'; 0")
            t1.setMuted(true)
            controller.setPinned(t1, true)
            after(0.5) { [self] in moveIt(t1) }
        }
    }

    private func moveIt(_ t1: Tab) {
        let wv = t1.liveWebView
        let before = controller.tabs.count
        guard let item = menu(t1, "Move Tab to New Window") else { check(false, "the tab menu offers Move Tab to New Window"); return finish() }
        check(item.isEnabled, "the tab menu offers Move Tab to New Window, enabled")
        let windowsBefore = (NSApp.delegate as? AppDelegate)?.windows.count ?? 0
        guard let action = item.action, NSApp.sendAction(action, to: item.target, from: item),
              let wc = (NSApp.delegate as? AppDelegate)?.windows.last, wc !== controller else {
            check(false, "a new window opened"); return finish()
        }
        moved = wc
        check(((NSApp.delegate as? AppDelegate)?.windows.count ?? 0) == windowsBefore + 1 && wc.window?.isVisible == true, "a new window opened")
        check(controller.tabs.count == before - 1 && !controller.tabs.contains { $0 === t1 } && controller.current != nil,
              "the tab left this window, another tab is shown (\(controller.tabs.count) tabs)")
        check(wc.tabs.count == 1 && wc.current === t1 && t1.liveWebView === wv && wv?.superview != nil && wv?.window === wc.window,
              "it is the new window's only tab, same web view, on screen there")
        check(wv?.navigationDelegate === wc && wv?.uiDelegate === wc, "its page reports to the new window")
        check(t1.isPinned && t1.isMuted, "still pinned and muted")
        check(wc.window?.title == "Moved page", "the new window shows its title")
        check(!controller.sessionWindow().tabs.contains { $0.url.contains("n=1") } && wc.sessionWindow().tabs.first?.url.contains("n=1") == true,
              "the session lists it under the new window only")
        wv?.evaluateJavaScript("window.zsMark") { [self] r, _ in
            check((r as? Int) == 42, "the page kept running: its script state is there (no reload)")
            t1.liveWebView?.evaluateJavaScript("document.title = 'Retitled'; 0")
            after(0.5) { [self] in
                check(wc.tabButtons.first?.toolTip?.hasPrefix("Retitled") == true && wc.window?.title == "Retitled",
                      "a new title reaches the new window's strip and title (\(wc.window?.title ?? "-"))")
                check(controller.tabButtons.count == controller.tabs.count, "the old window's strip has one button per tab")
                navigateThere(wc, t1)
            }
        }
    }

    private func navigateThere(_ wc: BrowserWindowController, _ t1: Tab) {
        var done = false
        wc.onFinishLoad = { [self] t in
            guard !done, t === t1 else { return }
            done = true
            wc.onFinishLoad = nil
            check(n(t1) == 2,"a load in the moved tab finishes in the new window (\(t1.url?.absoluteString ?? "-"))")
            sleepThere(wc, t1)
        }
        wc.open(url(2), typed: true)
        after(8) { [self] in if !done { done = true; check(false, "a load in the moved tab finishes in the new window"); sleepThere(wc, t1) } }
    }

    private func sleepThere(_ wc: BrowserWindowController, _ t1: Tab) {
        // A second tab in the new window, so the moved one can go to sleep.
        wc.makeTab(selecting: true, restoring: Tab.Closed(index: 1, url: url(3), title: "Charlie", state: nil))
        t1.suspend(canSleep: { true }) { [self] slept in
            check(slept && t1.isSuspended, "the moved tab can sleep in the new window")
            wc.select(t1)
            let wv = t1.liveWebView
            check(wv?.navigationDelegate === wc && wv?.uiDelegate === wc, "woken up, its new web view reports to the new window")
            check(menu(t1, "Move Tab to New Window", in: wc).map { $0.isEnabled } == true && wc.tabs.count == 2,
                  "with two tabs it can move on again")
            guard let other = wc.tabs.first(where: { $0 !== t1 }) else { check(false, "a background tab"); return finish() }
            moveSleeping(wc, t1, other)
        }
    }

    /// A background tab, asleep, moved on: it wakes in its own window, reporting there.
    private func moveSleeping(_ wc: BrowserWindowController, _ t1: Tab, _ other: Tab) {
        // Loaded first: a page still loading can't be checked for typed text, so it stays awake.
        after(1.5) { [self] in moveSleepingLoaded(wc, t1, other) }
    }

    private func moveSleepingLoaded(_ wc: BrowserWindowController, _ t1: Tab, _ other: Tab) {
        other.suspend(canSleep: { true }) { [self] slept in
            check(slept && other.isSuspended && wc.current === t1,
                  "a background tab asleep (slept \(slept), suspended \(other.isSuspended), front \(wc.current === t1), \(other.url?.absoluteString ?? "-"))")
            guard let w3 = wc.moveToNewWindow(other) else { check(false, "a sleeping background tab can be moved"); return finish() }
            check(wc.tabs.count == 1 && wc.current === t1 && w3.current === other && w3.tabs.count == 1,
                  "a sleeping background tab moves; the front tab stays in front")
            check(wc.tabButtons.count == 1 && (wc.tabButtons.first as? TabButton)?.tab === t1
                  && wc.sessionWindow().tabs.count == 1 && w3.sessionWindow().tabs.count == 1,
                  "the old window's strip and session drop it, the new one's have it")
            check(other.liveWebView?.navigationDelegate === w3 && other.liveWebView?.uiDelegate === w3,
                  "it wakes in the new window, reporting there")
            w3.tabs.forEach { w3.close($0, remember: false) }
            check(wc.tabs.count == 1 && menu(t1, "Move Tab to New Window", in: wc)?.isEnabled == false && wc.moveToNewWindow(t1) == nil
                  && wc.tabs.first === t1, "a window's only tab can't be moved (greyed out, does nothing)")
            privateWindow()
        }
    }

    private func privateWindow() {
        let p = BrowserWindowController(initialURL: nil, mode: .private)
        let a = p.makeTab(selecting: false, restoring: Tab.Closed(index: 1, url: url(4), title: "Delta", state: nil))
        check(p.tabs.count == 2 && menu(a, "Move Tab to New Window", in: p)?.isEnabled == false && p.moveToNewWindow(a) == nil && p.tabs.count == 2,
              "in a private window it is greyed out and does nothing")
        p.tabs.forEach { p.close($0, remember: false) }
        tearing()
    }

    // MARK: Tearing a tab off the strip

    /// Like `drag`, with a height per step (window coordinates).
    private func dragPath(_ t: Tab, in w: BrowserWindowController, _ path: [NSPoint], escape: Bool = false) {
        guard let b = w.tabButtons.compactMap({ $0 as? TabButton }).first(where: { $0.tab === t }), let win = w.window else {
            check(false, "a button for the tab"); return
        }
        let r = b.convert(b.bounds, to: nil)
        func ev(_ type: NSEvent.EventType, _ p: NSPoint) -> NSEvent? {
            NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: win.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                               pressure: type == .leftMouseUp ? 0 : 1)
        }
        for p in path { if let e = ev(.leftMouseDragged, p) { NSApp.postEvent(e, atStart: false) } }
        if escape, let k = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: win.windowNumber, context: nil, characters: "\u{1b}",
                                           charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53) {
            NSApp.postEvent(k, atStart: false)
        }
        if let up = ev(.leftMouseUp, path.last ?? NSPoint(x: r.midX, y: r.midY)) { NSApp.postEvent(up, atStart: false) }
        if let down = ev(.leftMouseDown, NSPoint(x: r.midX, y: r.midY)) { b.mouseDown(with: down) }
    }

    private func tearing() {
        let windows = { (NSApp.delegate as? AppDelegate)?.windows.count ?? 0 }
        guard controller.tabs.count >= 3, let t = controller.tabs.last, let b = controller.tabButtons.last else {
            check(false, "three tabs to tear from (\(controller.tabs.count))"); return shootMoved()
        }
        let r = b.convert(b.bounds, to: nil)
        let count = controller.tabs.count, before = windows()
        // Just below the strip (sloppy reorder): stays.
        dragPath(t, in: controller, [NSPoint(x: r.midX, y: r.midY - 10), NSPoint(x: r.midX, y: r.minY - 30)])
        check(controller.tabs.count == count && windows() == before, "dragged 30 pt below the strip: stays in the strip")
        // Far down, then back to the strip before letting go: stays.
        dragPath(t, in: controller, [NSPoint(x: r.midX, y: r.midY - 10), NSPoint(x: r.midX, y: r.minY - 200), NSPoint(x: r.midX, y: r.midY)])
        check(controller.tabs.count == count && windows() == before, "dragged off and back onto the strip: stays")
        // Sideways (it moves), far down, Escape, let go: stays, back in its place.
        let moves = controller.tabDragMovesForTest
        let left = controller.tabButtons[controller.tabButtons.count - 2]
        let lx = left.convert(left.bounds, to: nil).minX
        dragPath(t, in: controller, [NSPoint(x: r.midX - 10, y: r.midY), NSPoint(x: lx + 2, y: r.midY), NSPoint(x: lx + 2, y: r.minY - 200)],
                 escape: true)
        check(controller.tabDragMovesForTest > moves && controller.tabs.count == count && controller.tabs.last === t && windows() == before,
              "moved sideways, torn off, Escape: stays, back in its place")
        check(controller.tabButtons.allSatisfy { $0.alphaValue == 1 } && controller.liftedTab == nil, "no tab left dimmed")
        // Far down and let go: a new window at the pointer. Lifted (dimmed) on the way.
        // Left of the middle: the new window fits without being pushed in from the right edge.
        let drop = NSPoint(x: 400, y: r.minY - 250)
        let wv = t.liveWebView
        var lifts: [Bool] = [], dimmed = false
        controller.onTabLiftForTest = { [self] tab, up in
            guard tab === t else { return }
            lifts.append(up)
            if up { dimmed = controller.tabButtons.contains { ($0 as? TabButton)?.tab === t && $0.alphaValue < 1 } }
        }
        dragPath(t, in: controller, [NSPoint(x: r.midX, y: r.midY - 10), drop])
        controller.onTabLiftForTest = nil
        check(lifts == [true, false] && dimmed, "off the strip the tab is lifted (dimmed), and set down after (\(lifts))")
        let wc = (NSApp.delegate as? AppDelegate)?.windows.last
        check(windows() == before + 1 && wc !== controller && wc?.current === t && wc?.tabs.count == 1 && wv != nil && t.liveWebView === wv
              && !controller.tabs.contains { $0 === t } && controller.tabs.count == count - 1,
              "dragged well below the strip and let go: its own new window, same page")
        if let wc, let w = wc.window, let src = controller.window, let b0 = wc.tabButtons.first {
            let pointer = src.convertPoint(toScreen: drop)
            w.contentView?.layoutSubtreeIfNeeded()
            let tabOnScreen = w.convertToScreen(b0.convert(b0.bounds, to: nil))
            let visible = (w.screen ?? NSScreen.main)?.visibleFrame ?? .zero
            check(abs(tabOnScreen.midY - pointer.y) < 3 && tabOnScreen.minX < pointer.x && pointer.x < tabOnScreen.maxX + 40,
                  "the new window opens with its tab under the pointer (tab \(tabOnScreen), pointer \(pointer))")
            check(visible.contains(w.frame), "and fully on screen, under the menu bar (\(w.frame) in \(visible))")
        }
        check(controller.tabButtons.allSatisfy { $0.alphaValue == 1 } && controller.liftedTab == nil, "the old strip isn't left dimmed")
        // A window's only tab can't be torn off.
        if let wc, let w = wc.window {
            let only = wc.tabs.first!
            let rb = wc.tabButtons.first!.convert(wc.tabButtons.first!.bounds, to: nil)
            dragPath(only, in: wc, [NSPoint(x: rb.midX, y: rb.midY - 10), NSPoint(x: rb.midX, y: rb.minY - 250)])
            check(wc.tabs.count == 1 && windows() == before + 1 && w.isVisible, "a window's only tab doesn't tear off")
            wc.tabs.forEach { wc.close($0, remember: false) }
        }
        shootMoved()
    }

    private var moved: BrowserWindowController?

    private func shootMoved() {
        guard let wc = moved else { return finish() }
        let url = URL(fileURLWithPath: output.deletingPathExtension().path + "-moved.png")
        SelfTest.writeWindowPNG(of: wc, to: url) { [self] error in
            if let error { print("reorder-test: screenshot failed \(error)") } else { print("reorder-test: wrote \(url.path)") }
            finish()
        }
    }

    private func load(_ u: URL, then: @escaping () -> Void) {
        var done = false
        controller.onFinishLoad = { [weak self] _ in
            guard !done else { return }
            done = true
            self?.controller.onFinishLoad = nil
            self?.after(0.3, then)
        }
        controller.open(u, typed: true)
    }

    private func finish() {
        print("reorder-test: \(failures == 0 ? "ALL PASS" : "\(failures) FAILED")")
        let code: Int32 = failures == 0 ? 0 : 1
        DispatchQueue.main.async { exit(code) }
    }

    private func shoot(suffix: String, then: @escaping () -> Void) {
        let url = URL(fileURLWithPath: output.deletingPathExtension().path + suffix + ".png")
        SelfTest.writeWindowPNG(of: controller, to: url) { error in
            if let error { print("reorder-test: screenshot failed \(error)") } else { print("reorder-test: wrote \(url.path)") }
            then()
        }
    }

    private func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }
}
