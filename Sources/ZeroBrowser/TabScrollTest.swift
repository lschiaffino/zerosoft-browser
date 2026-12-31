import AppKit
import BrowserCore
import WebKit

/// `ZeroBrowser --tabscroll-test out.png http://127.0.0.1:PORT/other.html`
/// (serve Tests/PinPages, any page works). Many tabs across the top: no
/// tab gets narrower than `TabStripScroll.minimumWidth` (a pinned one
/// than its letter), the strip scrolls instead of widening the window,
/// New Tab stays in view, the tab in front is always scrolled into view
/// (selected, opened in front, after a narrower window), a tab opened in
/// the background doesn't scroll the strip, a mouse wheel scrolls it, a
/// drag near either end scrolls it, and with few tabs nothing scrolls
/// and tabs share the row as before. The ends fade only where tabs are
/// hidden past them; VoiceOver's scroll-to-visible and keyboard focus
/// bring a far tab into view. Writes -overflow.png.
/// Prints PASS/FAIL, exits 0 only if all pass.
final class TabScrollTest {
    let controller: BrowserWindowController
    let output: URL
    let page: URL
    private var failures = 0

    init(controller: BrowserWindowController, output: URL, page: URL) {
        self.controller = controller
        self.output = output
        self.page = page
    }

    private func check(_ ok: Bool, _ name: String) {
        print("tabscroll-test: \(ok ? "PASS" : "FAIL") \(name)")
        if !ok { failures += 1 }
    }

    private func url(_ n: Int) -> URL {
        var c = URLComponents(url: page, resolvingAgainstBaseURL: false)!
        c.queryItems = [URLQueryItem(name: "n", value: String(n))]
        return c.url!
    }

    private var scroll: TabStripScrollView { controller.tabStripScroll }
    private func rect(_ v: NSView) -> NSRect { v.convert(v.bounds, to: nil) }
    private func layout() { controller.window?.contentView?.layoutSubtreeIfNeeded() }
    private func button(_ t: Tab?) -> NSButton? {
        controller.tabButtons.first { ($0 as? TabButton)?.tab === t }
    }
    /// Fully inside the strip's visible part.
    private func inView(_ t: Tab?) -> Bool {
        guard let b = button(t) else { return false }
        return inView(b)
    }

    func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in
            print("tabscroll-test: FAIL timed out"); self?.failures += 1; self?.finish()
        }
        controller.window?.setFrame(NSRect(x: 40, y: 40, width: 1200, height: 760), display: true)
        controller.open(url(0), typed: true)
        for i in 1..<30 {
            controller.makeTab(selecting: false, restoring: Tab.Closed(index: i, url: url(i), title: "Tab \(i) — a long page title that a strip cuts",
                                                                     state: nil))
        }
        if let t = controller.tabs.dropFirst(3).first { controller.setPinned(t, true) }
        after(1.0) { [self] in overflow() }
    }

    private func overflow() {
        layout()
        check(controller.tabAxis == .horizontal && controller.tabRow.map(controller.tabStrip.isDescendant(of:)) == true,
              "the tabs run across the top, inside the strip's scroller")
        let width = controller.window?.frame.width ?? 0
        check(abs(width - 1200) < 1, "30 tabs don't widen the window (\(width))")
        let rows = controller.tabButtons.map(rect)
        let pinned = controller.tabs.map(\.isPinned)
        let narrowest = zip(rows, pinned).filter { !$0.1 }.map(\.0.width).min() ?? 0
        check(narrowest >= CGFloat(TabStripScroll.minimumWidth) - 0.5, "no tab is narrower than \(TabStripScroll.minimumWidth) pt (\(narrowest))")
        let pin = zip(rows, pinned).first { $0.1 }?.0.width ?? 0
        check(pin >= CGFloat(TabStripScroll.pinnedMinimumWidth) - 0.5, "nor the pinned one than its letter (\(pin))")
        check(zip(rows, rows.dropFirst()).allSatisfy { $0.maxX <= $1.minX + 0.5 }, "tabs run left to right in tab order")
        check(scroll.stripContentWidth > scroll.stripVisibleWidth + 100, "the strip is longer than the row: it scrolls (\(scroll.stripContentWidth) vs \(scroll.stripVisibleWidth))")
        let plusButton = controller.tabRow?.arrangedSubviews.first { ($0 as? NSButton)?.action == #selector(BrowserWindowController.newTab(_:)) }
        let plus = plusButton.map(rect) ?? .zero, win = controller.window?.contentView?.bounds ?? .zero
        check(plus.width > 0 && plus.maxX <= win.maxX && plus.minX >= rect(scroll).maxX - 0.5, "New Tab stays in view, right of the strip (\(plus))")
        check(scroll.stripOrigin == 0 && inView(controller.tabs.first),
              "the first tab, in front, is in view (\(button(controller.tabs.first).map(rect) ?? .zero) in \(rect(scroll)))")
        check(fade() == [1, 1, 1, 0] && scroll.layer?.mask != nil, "at the start only the right end fades: more tabs that way (\(fade()))")

        // A tab opened in the background doesn't move the strip.
        controller.makeTab(selecting: false, restoring: Tab.Closed(index: controller.tabs.count, url: url(30), title: "Tab 30", state: nil))
        layout()
        check(scroll.stripOrigin == 0, "a tab opened in the background doesn't scroll the strip")

        // Selecting the last: scrolled to it.
        controller.select(controller.tabs[controller.tabs.count - 1])
        layout()
        check(inView(controller.current) && scroll.stripOrigin > 0, "selecting the last tab scrolls it into view (origin \(scroll.stripOrigin))")
        check(abs(scroll.stripOrigin - (scroll.stripContentWidth - scroll.stripVisibleWidth)) < 1, "all the way to the end, not past it")
        check(fade() == [0, 1, 1, 1], "at the end only the left end fades (\(fade()))")
        // And back to the first.
        controller.select(controller.tabs[0])
        layout()
        check(scroll.stripOrigin == 0 && inView(controller.current), "selecting the first scrolls back")

        // A new tab in front (⌘T): it is the last one, in view.
        controller.newTab(nil)
        layout()
        check(controller.current === controller.tabs.last && inView(controller.current), "a new tab in front is in view")

        // The tab in front moves (not another tab coming to the front): followed.
        controller.select(controller.tabs[6])
        layout()
        controller.moveTab(at: 6, to: controller.tabs.count - 1)
        layout()
        check(controller.current === controller.tabs.last && inView(controller.current), "moved to the end, the tab in front stays in view")
        if let t = controller.current {
            controller.setPinned(t, true)
            layout()
            check(controller.tabs.firstIndex { $0 === t } ?? 99 < 2 && inView(t), "pinned, it jumps to the start and the strip follows")
            controller.setPinned(t, false)
            layout()
            check(inView(t), "and unpinned, it is still in view")
        }

        // The mouse wheel scrolls the strip (down = toward the end).
        controller.select(controller.tabs[0])
        layout()
        if let cg = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: -3, wheel2: 0, wheel3: 0),
           let e = NSEvent(cgEvent: cg) {
            scroll.scrollWheel(with: e)
            let after1 = scroll.stripOrigin
            check(after1 > 0, "a wheel turned down scrolls the strip toward the end (\(after1))")
            if let back = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: 30, wheel2: 0, wheel3: 0),
               let e2 = NSEvent(cgEvent: back) {
                scroll.scrollWheel(with: e2)
                check(scroll.stripOrigin == 0, "and up, back to the start, never past it")
            }
        } else {
            check(false, "make a wheel event")
        }

        // A drag held near the right end scrolls; near the left, back.
        let area = rect(scroll)
        controller.autoscrollTabs(atWindowPoint: NSPoint(x: area.maxX - 4, y: area.midY))
        let o1 = scroll.stripOrigin
        check(o1 > 0, "a tab dragged near the right end scrolls the strip (\(o1))")
        controller.autoscrollTabs(atWindowPoint: NSPoint(x: area.maxX - 4, y: area.midY + 200))
        check(scroll.stripOrigin == o1, "but not when the pointer is far below the strip")
        controller.autoscrollTabs(atWindowPoint: NSPoint(x: area.minX + 4, y: area.midY))
        let o2 = scroll.stripOrigin
        check(o2 < o1, "near the left end, back")
        controller.autoscrollTabs(atWindowPoint: NSPoint(x: area.midX, y: area.midY))
        check(scroll.stripOrigin == o2, "in the middle it stays")
        scroll.scrollStrip(to: 400)
        check(scroll.stripOrigin == 400 && fade() == [0, 1, 1, 0], "scrolled to the middle, both ends fade (\(fade()))")
        // A tab just past the right end, brought in front: revealed clear of both fades.
        if let i = controller.tabButtons.firstIndex(where: { rect($0).minX > rect(scroll).maxX }), i < controller.tabs.count {
            controller.select(controller.tabs[i])
            layout()
            let loc = fadeLocations(), s = rect(scroll), r = button(controller.current).map(rect) ?? .zero
            let solid = loc.count == 4 ? (s.minX + CGFloat(loc[1]) * s.width, s.minX + CGFloat(loc[2]) * s.width) : (0, 0)
            check(fade() == [0, 1, 1, 0] && r.minX >= solid.0 - 0.5 && r.maxX <= solid.1 + 0.5,
                  "a tab revealed mid-strip sits clear of both fades (\(r.minX)-\(r.maxX) in \(solid))")
        }
        scroll.scrollStrip(to: 5)
        let l5 = fadeLocations().count == 4 ? fadeLocations()[1] * Double(scroll.stripVisibleWidth) : -1
        check(abs(l5 - 5) < 0.01 && fade().first == 0, "5 pt off the start, the left fade is just 5 pt (\(l5))")

        // Reached without the pointer: VoiceOver's AXScrollToVisible and
        // the keyboard's focus bring a scrolled-out tab into view, without
        // selecting it.
        controller.select(controller.tabs[0])
        layout()
        let front = controller.current
        if let far = button(controller.tabs[25]) {
            check(!inView(far), "a far tab is out of view before")
            far.accessibilityPerformAction(NSAccessibility.Action(rawValue: "AXScrollToVisible"))
            check(inView(far) && controller.current === front, "VoiceOver's scroll-to-visible brings it into view, still not selected")
        }
        scroll.scrollStrip(to: 0)
        if let far = button(controller.tabs[22]) {
            check(!inView(far), "another far tab is out of view")
            // With Full Keyboard Access the window really focuses it; without
            // it (the default) a button can't take focus, so call its hook.
            let fka = NSApp.isFullKeyboardAccessEnabled
            let took = fka ? controller.window?.makeFirstResponder(far) == true : far.becomeFirstResponder()
            check(took && inView(far) && controller.current === front,
                  "focused from the keyboard (\(fka ? "Full Keyboard Access" : "focus hook")), it scrolls into view")
            controller.window?.makeFirstResponder(nil)
        }

        // A narrower window: the tab in front stays in view once selected again.
        controller.select(controller.tabs[20])
        controller.window?.setFrame(NSRect(x: 40, y: 40, width: 760, height: 760), display: true)
        layout()
        let narrowRows = controller.tabButtons.map(rect)
        let narrowest2 = zip(narrowRows, controller.tabs.map(\.isPinned)).filter { !$0.1 }.map(\.0.width).min() ?? 0
        check(narrowest2 >= CGFloat(TabStripScroll.minimumWidth) - 0.5 && abs((controller.window?.frame.width ?? 0) - 760) < 1,
              "a narrower window keeps the minimum width and its own size (\(narrowest2))")
        check(inView(controller.current), "the tab in front stays in view as the window narrows")
        controller.window?.setFrame(NSRect(x: 40, y: 40, width: 1200, height: 760), display: true)
        layout()
        check(scroll.stripOrigin <= scroll.stripContentWidth - scroll.stripVisibleWidth + 0.5, "wider again: never scrolled past the end")
        after(0.6) { [self] in shoot("-overflow") { [self] in intoScrolled() } }
    }

    /// A tab dragged from another window and held at the right end of this
    /// long strip: the strip scrolls, the insertion bar stays drawn inside
    /// its end, and the tab lands among tabs that were hidden.
    private func intoScrolled() {
        guard let app = NSApp.delegate as? AppDelegate, let win = controller.window else { check(false, "the app"); return few() }
        // Headless, other apps' windows sit over ours: this app's topmost window at the point stands in.
        BrowserWindowController.windowNumberAt = { p in
            NSApp.orderedWindows.first { $0.isVisible && NSMouseInRect(p, $0.frame, false) }?.windowNumber ?? 0
        }
        controller.select(controller.tabs[0])
        layout()
        // Under this window's strip and to the left: never over its right end.
        let w2 = BrowserWindowController(initialURL: url(99))
        app.show(w2)
        w2.window?.setFrame(NSRect(x: win.frame.minX, y: win.frame.minY, width: 520, height: 320), display: true)
        w2.window?.orderFront(nil)
        after(0.6) { [self] in dragFrom(w2) }
    }

    private func dragFrom(_ w2: BrowserWindowController) {
        guard let w2win = w2.window, let win = controller.window, let t = w2.tabs.first,
              let b = w2.tabButtons.compactMap({ $0 as? TabButton }).first(where: { $0.tab === t }) else {
            check(false, "the second window's tab"); return few()
        }
        w2win.contentView?.layoutSubtreeIfNeeded()
        layout()
        let visibleBefore = controller.tabButtons.lastIndex(where: inView) ?? 0
        check(scroll.stripOrigin == 0, "the long strip starts at its start")
        // Into this window's strip, near its right end: each move there is a
        // scroll step. (The loop's held-still tick can't run headless: no
        // button is really down, so the loop ends at its first idle turn.)
        let area = rect(scroll)
        let end = w2win.convertPoint(fromScreen: win.convertPoint(toScreen: NSPoint(x: area.maxX - 6, y: area.midY)))
        check(w2.dropTarget(atScreen: win.convertPoint(toScreen: NSPoint(x: area.maxX - 6, y: area.midY)), for: t) === controller,
              "this strip is where the other window's tab would land")
        let r = b.convert(b.bounds, to: nil)
        func ev(_ type: NSEvent.EventType, _ p: NSPoint) -> NSEvent? {
            NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: w2win.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                               pressure: type == .leftMouseUp ? 0 : 1)
        }
        let shown = controller.dropMarkerShownForTest
        var path = [NSPoint(x: r.midX, y: r.midY - 10)]
        path += Array(repeating: end, count: 12)
        for p in path { if let e = ev(.leftMouseDragged, p) { NSApp.postEvent(e, atStart: false) } }
        // Look at the bar just before letting go: drawn, inside the strip's end.
        var barSeen = false
        var midDragOrigin: CGFloat = 0
        controller.onDropMarkerForTest = { [weak self] in
            guard let self else { return }
            midDragOrigin = max(midDragOrigin, self.scroll.stripOrigin)
            guard let m = self.controller.dropMarker, !m.isHidden else { return }
            let f = m.convert(m.bounds, to: nil)
            if f.minX >= area.maxX - CGFloat(TabStripScroll.minimumWidth) - 4 && f.maxX <= area.maxX + 0.5 { barSeen = true }
        }
        if let up = ev(.leftMouseUp, end) { NSApp.postEvent(up, atStart: false) }
        if let down = ev(.leftMouseDown, NSPoint(x: r.midX, y: r.midY)) { b.mouseDown(with: down) }
        controller.onDropMarkerForTest = nil
        let o = midDragOrigin
        check(o >= 100, "held at the right end, the long strip scrolled toward its hidden tabs during the drag (\(o))")
        check(controller.dropMarkerShownForTest > shown && barSeen, "the insertion bar was drawn by the strip's right end, inside it")
        let at = controller.tabs.firstIndex { $0 === t }
        // Without the scroll it lands beside the tab cut at the edge
        // (visibleBefore + 1 or + 2); 14 pt steps past 100 pt move it further.
        check(at.map { $0 >= visibleBefore + 3 } == true,
              "let go there: the tab lands past the tab cut at the edge, among tabs that were out of view (at \(at ?? -1), last in view was \(visibleBefore))")
        after(0.5) { [self] in shoot("-into") { [self] in few() } }
    }

    private func few() {
        // Down to three tabs: nothing scrolls, the tabs share the row as before.
        while controller.tabs.count > 3, let t = controller.tabs.last { controller.close(t, remember: false) }
        layout()
        check(scroll.stripContentWidth <= scroll.stripVisibleWidth + 0.5 && scroll.stripOrigin == 0,
              "three tabs fit: nothing scrolls (\(scroll.stripContentWidth) in \(scroll.stripVisibleWidth))")
        let rows = controller.tabButtons.map(rect)
        check(rows.allSatisfy { $0.width <= CGFloat(TabStripScroll.maximumWidth) + 0.5 }
              && rows.filter { $0.width > 100 }.count >= 2, "and they keep their width (\(rows.map(\.width)))")
        check(controller.tabButtons.allSatisfy(inView), "every tab is in view")
        check(scroll.fadeStopsShown == nil && scroll.layer?.mask == nil, "nothing hidden: no fade, no mask")
        let pinnedWidths = zip(rows, controller.tabs.map(\.isPinned)).filter { $0.1 }.map(\.0.width)
        check(!pinnedWidths.isEmpty && pinnedWidths.allSatisfy { $0 <= CGFloat(TabStripScroll.pinnedMaximumWidth) + 0.5 },
              "a pinned tab stays compact with room to spare (\(pinnedWidths))")
        let plusButton = controller.tabRow?.arrangedSubviews.first { ($0 as? NSButton)?.action == #selector(BrowserWindowController.newTab(_:)) }
        let plus = plusButton.map(rect) ?? .zero
        let last = rows.last ?? .zero
        check(plus.minX >= last.maxX && plus.minX - last.maxX < 20, "New Tab sits right after the last tab, as before (\(plus), last tab ends \(last.maxX))")
        if let cg = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: -3, wheel2: 0, wheel3: 0),
           let e = NSEvent(cgEvent: cg) {
            scroll.scrollWheel(with: e)
            check(scroll.stripOrigin == 0, "a wheel over a strip that fits moves nothing")
        }
        finish()
    }

    /// The fade now shown, as opacities left to right ([] for none).
    private func fade() -> [Double] { scroll.fadeStopsShown?.map(\.opacity) ?? [] }
    private func fadeLocations() -> [Double] { scroll.fadeStopsShown?.map(\.location) ?? [] }

    /// Its whole width within the strip's visible part (and on the row).
    private func inView(_ b: NSButton) -> Bool {
        let s = rect(scroll), r = rect(b)
        return r.width > 0 && r.minX >= s.minX - 0.5 && r.maxX <= s.maxX + 0.5 && r.midY > s.minY && r.midY < s.maxY
    }

    private func shoot(_ suffix: String, then: @escaping () -> Void) {
        let url = URL(fileURLWithPath: output.deletingPathExtension().path + suffix + ".png")
        SelfTest.writeWindowPNG(of: controller, to: url) { error in
            if let error { print("tabscroll-test: screenshot failed \(error)") } else { print("tabscroll-test: wrote \(url.path)") }
            then()
        }
    }

    private func finish() {
        print("tabscroll-test: \(failures == 0 ? "ALL PASS" : "\(failures) FAILED")")
        let code: Int32 = failures == 0 ? 0 : 1
        DispatchQueue.main.async { exit(code) }
    }

    private func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }
}
