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
/// new order. Prints PASS/FAIL per check, exits 0 only if all pass.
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
        shoot(suffix: "-dragged") { [self] in finish() }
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
