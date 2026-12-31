import AppKit
import BrowserCore
import WebKit

/// `ZeroBrowser --verticaltabs-test out.png http://127.0.0.1:PORT/other.html`
/// (serve Tests/PinPages, any page works). View ▸ Show Tabs Vertically:
/// the same tabs move to a column on the left (top row gone, toolbar beside
/// the window buttons, page right of the column), rows in tab order with
/// full titles (pinned ones too), a click selects, a drag down reorders,
/// Escape puts back, a sideways drag lifts the tab to tear it off, the
/// insertion bar runs across the column, a long column scrolls to the tab
/// in front, a new window follows the setting, the real defaults are never
/// touched; Show Tabs at the Top brings the strip back as it was.
/// Writes -vertical.png and -top.png. Prints PASS/FAIL, exits 0 only if all pass.
final class VerticalTabsTest {
    let controller: BrowserWindowController
    let output: URL
    let page: URL
    private var failures = 0
    private var realDefault: Any?

    init(controller: BrowserWindowController, output: URL, page: URL) {
        self.controller = controller
        self.output = output
        self.page = page
    }

    private func check(_ ok: Bool, _ name: String) {
        print("verticaltabs-test: \(ok ? "PASS" : "FAIL") \(name)")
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

    private var order: [Int] { controller.tabs.map(n) }
    private func tab(_ number: Int) -> Tab? { controller.tabs.first { n($0) == number } }
    private func button(_ t: Tab) -> TabButton? {
        controller.tabButtons.compactMap { $0 as? TabButton }.first { $0.tab === t }
    }
    private func rect(_ v: NSView) -> NSRect { v.convert(v.bounds, to: nil) }

    private func menuItem(_ action: Selector) -> NSMenuItem? {
        func find(_ m: NSMenu?) -> NSMenuItem? {
            for i in m?.items ?? [] {
                if i.action == action { return i }
                if let f = find(i.submenu) { return f }
            }
            return nil
        }
        return find(NSApp.mainMenu)
    }

    func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        realDefault = UserDefaults.standard.object(forKey: VerticalTabsSetting.key)
        BrowserWindowController.windowNumberAt = { p in
            NSApp.orderedWindows.first { $0.isVisible && NSMouseInRect(p, $0.frame, false) }?.windowNumber ?? 0
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in
            print("verticaltabs-test: FAIL timed out"); self?.failures += 1; self?.finish()
        }
        controller.open(url(0), typed: true)
        for i in 1..<30 {
            controller.makeTab(selecting: false, restoring: Tab.Closed(index: i, url: url(i), title: "Tab \(i) — a long page title that a strip cuts",
                                                                     state: nil))
        }
        if let t5 = tab(5) { controller.setPinned(t5, true) }
        after(1.5) { [self] in toVertical() }
    }

    private func toVertical() {
        guard let item = menuItem(#selector(BrowserWindowController.toggleVerticalTabs(_:))), let action = item.action else {
            check(false, "View ▸ Show Tabs Vertically"); return finish()
        }
        check(controller.tabAxis == .horizontal && controller.tabColumn.isHidden && controller.tabRow.map(controller.tabStrip.isDescendant(of:)) == true,
              "tabs start across the top")
        // Regression (#95): a window opened with tabs at the top had no left
        // edge for the page, which could lay out 0 pt wide (clicks fell on nothing).
        for wc in [controller, BrowserWindowController(initialURL: url(44))] {
            wc.window?.contentView?.layoutSubtreeIfNeeded()
            let page = wc.webContainer.convert(wc.webContainer.bounds, to: nil)
            let wv = wc.current?.webView
            let wvFrame = wv.map { $0.convert($0.bounds, to: nil) } ?? .zero
            check(page.minX == 0 && page.width > 300 && wvFrame.width > 300
                  && !wc.horizontalOnly.isEmpty && wc.horizontalOnly.allSatisfy(\.isActive) && !wc.verticalOnly.contains(where: \.isActive),
                  "with the tabs at the top the page starts at the window's left edge and has its width (page \(page), web view \(wvFrame))")
            if wc !== controller { wc.tabs.forEach { wc.close($0, remember: false) } }
        }
        let startWidth = controller.window?.frame.width ?? 0
        check(startWidth <= 1280, "30 tabs across the top don't widen the window (\(startWidth))")
        defer {
            let w = controller.window?.frame.width ?? 0
            check(w <= 1280, "nor does the column (\(w))")
        }
        _ = controller.validateMenuItem(item)
        check(item.title == "Show Tabs Vertically" && item.menu?.title == "View", "View ▸ Show Tabs Vertically")
        let horizontalWidth = controller.tabButtons.first.map { rect($0).width } ?? 0
        NSApp.sendAction(action, to: controller, from: item)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        _ = controller.validateMenuItem(item)
        check(VerticalTabsSetting.isOn && controller.tabAxis == .vertical, "it turns vertical tabs on")
        check(item.title == "Show Tabs at the Top", "and the item now reads Show Tabs at the Top")
        check(UserDefaults.standard.object(forKey: VerticalTabsSetting.key).map { "\($0)" } == realDefault.map { "\($0)" },
              "a test session never writes the real setting")
        check(!controller.tabColumn.isHidden && controller.tabRow?.isHidden == true && controller.tabStrip.isDescendant(of: controller.tabColumn),
              "the tabs are in the left column, the top row is gone")
        check(controller.tabButtons.count == controller.tabs.count, "one row per tab (\(controller.tabButtons.count))")
        let col = rect(controller.tabColumn)
        let page = rect(controller.webContainer)
        check(col.minX == 0 && abs(col.width - BrowserWindowController.tabColumnWidth) < 1 && page.minX >= col.maxX - 0.5,
              "the column is on the left, the page right of it (column \(col), page \(page))")
        let back = rect(controller.backButton)
        let contentHeight = controller.window?.contentView?.bounds.height ?? 0
        check(back.minX >= 70 && contentHeight - back.maxY < 10, "the toolbar moves up beside the window buttons (\(back))")
        let rows = controller.tabButtons.map(rect)
        let inOrder = zip(rows, rows.dropFirst()).allSatisfy { $0.minY > $1.maxY - 0.5 }
        check(inOrder, "rows run top to bottom in tab order")
        let w = rows.first?.width ?? 0
        check(rows.allSatisfy { abs($0.width - w) < 0.5 } && w > BrowserWindowController.tabColumnWidth - 30 && w > horizontalWidth,
              "rows are full width, wider than strip tabs (\(w) vs \(horizontalWidth))")
        if let t5 = tab(5), let b = button(t5) {
            check(b.title == t5.displayTitle && b.image != nil && controller.tabs.first === t5,
                  "a pinned tab shows its whole title and a pin, first (\(b.title))")
        }
        if let t3 = tab(3), let b = button(t3) {
            check(b.title.count > 28 && b.title == t3.displayTitle, "a long title isn't cut to the strip's 28 characters")
        }
        clicking()
    }

    private func mouse(_ type: NSEvent.EventType, _ p: NSPoint) -> NSEvent? {
        NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                           windowNumber: controller.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1,
                           pressure: type == .leftMouseUp ? 0 : 1)
    }

    private func dragPath(_ t: Tab, _ path: [NSPoint], escape: Bool = false, thenThrough later: [NSPoint] = []) {
        guard let b = button(t), let w = controller.window else { check(false, "a row for the tab"); return }
        let r = rect(b)
        for p in path { if let e = mouse(.leftMouseDragged, p) { NSApp.postEvent(e, atStart: false) } }
        if escape, let k = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: w.windowNumber, context: nil, characters: "\u{1b}",
                                           charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53) {
            NSApp.postEvent(k, atStart: false)
        }
        for p in later { if let e = mouse(.leftMouseDragged, p) { NSApp.postEvent(e, atStart: false) } }
        if let up = mouse(.leftMouseUp, (path + later).last ?? NSPoint(x: r.midX, y: r.midY)) { NSApp.postEvent(up, atStart: false) }
        if let down = mouse(.leftMouseDown, NSPoint(x: r.midX, y: r.midY)) { b.mouseDown(with: down) }
    }

    private func mid(_ t: Tab) -> NSPoint { button(t).map { let r = rect($0); return NSPoint(x: r.midX, y: r.midY) } ?? .zero }

    private func clicking() {
        guard let t2 = tab(2), let t1 = tab(1), let t3 = tab(3), let t4 = tab(4) else { check(false, "tabs 1–4"); return finish() }
        dragPath(t2, [])
        check(controller.current === t2, "a click on a row shows its tab")
        check(order.prefix(5) == [5, 0, 1, 2, 3], "order before dragging (\(order.prefix(6)))")
        // Tab 1 dragged down past tab 3's middle, in steps.
        let a = mid(t1), z = mid(t3)
        let steps = (1...8).map { NSPoint(x: a.x, y: a.y + (z.y - 4 - a.y) * CGFloat($0) / 8) }
        dragPath(t1, steps)
        check(Array(order.prefix(5)) == [5, 0, 2, 3, 1], "dragging a row down past its neighbours moves it there (\(order.prefix(6)))")
        check(controller.current === t1, "the dragged tab is in front")
        // Escape mid-drag: back in place, later moves ignored.
        let moves = controller.tabDragMovesForTest
        let b4 = mid(t4)
        dragPath(t4, [NSPoint(x: b4.x, y: b4.y + 20), NSPoint(x: b4.x, y: mid(t2).y + 8)], escape: true,
                 thenThrough: [NSPoint(x: b4.x, y: mid(t2).y + 30)])
        check(controller.tabDragMovesForTest > moves && Array(order.prefix(6)) == [5, 0, 2, 3, 1, 4],
              "Escape puts the row back (\(order.prefix(6)))")
        // An unpinned row dragged to the very top stops under the pinned one.
        let b0 = mid(t4)
        dragPath(t4, [NSPoint(x: b0.x, y: b0.y + 10), NSPoint(x: b0.x, y: b0.y + 2000)])
        check(Array(order.prefix(3)) == [5, 4, 0], "an unpinned row can't go above the pinned block (\(order.prefix(4)))")
        // Down past the bottom of the window: it reorders, never tears off.
        let before = (NSApp.delegate as? AppDelegate)?.windows.count ?? 0
        var lifts: [Bool] = []
        controller.onTabLiftForTest = { tab, up in if tab === t4 { lifts.append(up) } }
        let c = mid(t4)
        dragPath(t4, [NSPoint(x: c.x, y: c.y - 10), NSPoint(x: c.x, y: -400)], escape: true)
        check(!lifts.contains(true), "dragged down off the window, a row is not lifted (\(lifts))")
        lifts = []
        // Sideways far over the page: lifted (it would tear off), Escape keeps it.
        let d = mid(t4)
        dragPath(t4, [NSPoint(x: d.x + 10, y: d.y), NSPoint(x: d.x + 400, y: d.y)], escape: true)
        controller.onTabLiftForTest = nil
        check(lifts.first == true && lifts.last == false, "dragged sideways over the page, it lifts to tear off, set down after (\(lifts))")
        check(((NSApp.delegate as? AppDelegate)?.windows.count ?? 0) == before && controller.tabs.contains { $0 === t4 },
              "Escape keeps it in this window")
        check(controller.tabButtons.allSatisfy { $0.alphaValue == 1 } && controller.liftedTab == nil, "no row left dimmed")
        // A small sideways wobble still reorders, it doesn't lift.
        lifts = []
        controller.onTabLiftForTest = { tab, up in if tab === t4 { lifts.append(up) } }
        let e = mid(t4)
        dragPath(t4, [NSPoint(x: e.x + 10, y: e.y), NSPoint(x: e.x + 60, y: e.y)])
        controller.onTabLiftForTest = nil
        check(!lifts.contains(true) && controller.tabs.contains { $0 === t4 }, "a short sideways move stays in the column (\(lifts))")
        marker()
    }

    private func marker() {
        controller.showDropMarker(2)
        let bar = controller.dropMarker.map { controller.window?.contentView?.convert($0.frame, to: nil) ?? .zero } ?? .zero
        let r1 = rect(controller.tabButtons[1]), r2 = rect(controller.tabButtons[2])
        check(controller.dropMarker != nil && bar.height == 2 && bar.width > 150 && bar.midY <= r1.minY + 1 && bar.midY >= r2.maxY - 1,
              "the insertion bar is a line across the column between rows 2 and 3 (\(bar))")
        controller.showDropMarker(nil)
        // Drop onto this column from elsewhere: under the pointer's row.
        if let w = controller.window, let other = tab(10) {
            let p = w.convertPoint(toScreen: NSPoint(x: r2.midX, y: r2.midY - 4))
            let at = controller.insertionIndex(for: other, atScreen: p)
            check(at == 3, "a tab arriving over the third row's lower half lands after it (\(at))")
        }
        scrolling()
    }

    private func scrolling() {
        guard let last = controller.tabs.last else { return finish() }
        let clip = controller.tabColumnScroll.contentView
        check(controller.tabColumnDoc.frame.height > clip.bounds.height, "30 rows overflow the column (it scrolls)")
        fading()
        // A row dragged to the column's bottom edge scrolls the list and goes past the rows in view.
        clip.scroll(to: .zero)
        controller.tabColumnScroll.reflectScrolledClipView(clip)
        if let t6 = tab(6) {
            let area = controller.tabAreaInWindow
            let visibleRows = controller.tabButtons.filter { area.contains(NSPoint(x: rect($0).midX, y: rect($0).midY)) }.count
            let s = mid(t6)
            dragPath(t6, [NSPoint(x: s.x, y: s.y - 10)] + Array(repeating: NSPoint(x: s.x, y: area.minY + 6), count: 12))
            let place = controller.tabs.firstIndex { $0 === t6 } ?? 0
            check(clip.bounds.origin.y > 50 && place >= visibleRows,
                  "held at the bottom edge, the column scrolls and the row goes past the rows in view (scrolled \(clip.bounds.origin.y), place \(place) of \(visibleRows) in view)")
        }
        controller.select(last)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        if let b = button(last) {
            let r = b.convert(b.bounds, to: clip)
            check(clip.bounds.contains(r), "the tab in front is scrolled into view (\(r) in \(clip.bounds))")
        }
        // A new window follows the setting.
        let w2 = BrowserWindowController(initialURL: url(40))
        check(w2.tabAxis == .vertical && !w2.tabColumn.isHidden && w2.tabButtons.count == 1, "a new window opens with its tabs on the side")
        w2.tabs.forEach { w2.close($0, remember: false) }
        resizing()
        VerticalTabsSetting.width = 300 // the screenshot shows a widened column
        if let t2 = tab(2) { controller.select(t2) }
        after(1.0) { [self] in
            shoot("-vertical") { [self] in collapsing() }
        }
    }

    /// The column's top and bottom fade where rows are scrolled out of
    /// view (and only there), the mask runs the right way up, and a row
    /// brought into view sits clear of both fades.
    private func fading() {
        let s = controller.tabColumnScroll, clip = s.contentView
        func fade() -> [Double] { s.fadeStopsShown?.map(\.opacity) ?? [] }
        func scroll(_ y: CGFloat) { clip.scroll(to: NSPoint(x: 0, y: y)); s.reflectScrolledClipView(clip) }
        let maxY = s.columnContentHeight - s.columnVisibleHeight
        scroll(0)
        check(fade() == [1, 1, 1, 0] && s.layer?.mask != nil, "at the top only the bottom fades: more rows below (\(fade()))")
        // The mask itself, rendered: clear at the bottom, solid at the top.
        if let (top, bottom) = maskAlpha(s) {
            check(top > 0.9 && bottom < 0.2, "the mask runs top to bottom: solid top, faded bottom (alpha \(top) / \(bottom))")
        } else { check(false, "the mask renders") }
        onScreenOrientation()
        scroll(maxY)
        check(fade() == [0, 1, 1, 1], "at the bottom only the top fades (\(fade()))")
        if let (top, bottom) = maskAlpha(s) {
            check(top < 0.2 && bottom > 0.9, "scrolled to the end, the top is the faded end (alpha \(top) / \(bottom))")
        }
        scroll(maxY / 2)
        check(fade() == [0, 1, 1, 0], "mid-list, both ends fade (\(fade()))")
        scroll(5)
        let loc = s.fadeStopsShown?.map(\.location) ?? []
        check(loc.count == 4 && abs(loc[1] * Double(s.columnVisibleHeight) - 5) < 0.01, "5 pt from the top, the top fade is just 5 pt (\(loc))")
        // A row just below the list's end, brought in front: clear of both fades.
        scroll(0)
        let area = controller.tabAreaInWindow
        if let hidden = controller.tabs.first(where: { t in button(t).map { rect($0).maxY < area.minY } ?? false }) {
            controller.select(hidden)
            controller.window?.contentView?.layoutSubtreeIfNeeded()
            let r = button(hidden).map(rect) ?? .zero, a = controller.tabAreaInWindow, f = CGFloat(TabStripScroll.fadeWidth)
            check(r.minY >= a.minY + f - 0.5 && r.maxY <= a.maxY - f + 0.5,
                  "a row selected below the fold is scrolled in clear of the fades (\(r.minY)-\(r.maxY) in \(a.minY + f)-\(a.maxY - f))")
            // Keyboard focus (Full Keyboard Access, VoiceOver) also brings a far row in, with its margin.
            scroll(0)
            if let b = button(hidden) {
                controller.revealFocusedTabButton(b)
                let r2 = rect(b)
                check(r2.minY >= a.minY + f - 0.5, "a focused row below the fold is scrolled in clear of the fade (\(r2.minY))")
            }
        } else { check(false, "a row below the fold to select") }
        // Few rows: nothing hidden, no mask.
        let w2 = BrowserWindowController(initialURL: url(41))
        w2.window?.contentView?.layoutSubtreeIfNeeded()
        w2.tabColumnScroll.updateFade()
        check(w2.tabColumnScroll.fadeStopsShown == nil && w2.tabColumnScroll.layer?.mask == nil, "one row: no fade, no mask")
        w2.tabs.forEach { w2.close($0, remember: false) }
        w2.window?.close()
    }

    /// What the window server shows (an app may always capture its own
    /// windows): the column painted red, scrolled to the top, is red at
    /// the top and the window's background at the bottom. Skipped where
    /// the capture isn't there (no display).
    private func onScreenOrientation() {
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        let s = controller.tabColumnScroll
        guard let w = controller.window, let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else {
            return print("verticaltabs-test: SKIP on-screen mask check (no capture)")
        }
        let capture = unsafeBitCast(sym, to: Capture.self)
        s.drawsBackground = true
        s.backgroundColor = .systemRed
        s.display()
        w.displayIfNeeded()
        CATransaction.flush()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.3))
        defer { s.drawsBackground = false; s.display() }
        // Screen coordinates, top-left origin.
        let r = w.convertToScreen(s.convert(s.bounds, to: nil))
        let screenH = NSScreen.screens.first?.frame.height ?? 0
        let topLeft = CGRect(x: r.minX, y: screenH - r.maxY, width: r.width, height: r.height)
        // kCGWindowListOptionIncludingWindow, kCGWindowImageBestResolution
        guard let img = capture(topLeft, 1 << 3, UInt32(w.windowNumber), 1 << 3)?.takeRetainedValue(), img.height > 20 else {
            return print("verticaltabs-test: SKIP on-screen mask check (capture empty)")
        }
        let rep = NSBitmapImageRep(cgImage: img)
        func redness(_ y: Int) -> CGFloat {
            guard let c = rep.colorAt(x: img.width / 2, y: y)?.usingColorSpace(.sRGB) else { return -1 }
            return c.redComponent - max(c.greenComponent, c.blueComponent)
        }
        let top = redness(3), bottom = redness(img.height - 3)
        check(top > 0.4 && bottom < 0.2, "on screen, scrolled to the top: the top is solid, the bottom faded (red \(top) / \(bottom))")
    }

    /// The column's mask, rendered: its alpha near the top and the bottom.
    private func maskAlpha(_ s: NSView) -> (CGFloat, CGFloat)? {
        guard let mask = s.layer?.mask else { return nil }
        let w = max(1, Int(mask.bounds.width)), h = max(1, Int(mask.bounds.height))
        guard h > 20, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // The layer as AppKit composites it: flipped when its superlayer is.
        if s.layer?.contentsAreFlipped() == true {
            ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: 1, y: -1)
        }
        mask.render(in: ctx)
        guard let img = ctx.makeImage() else { return nil }
        let rep = NSBitmapImageRep(cgImage: img) // row 0 is the top
        guard let top = rep.colorAt(x: w / 2, y: 1), let bottom = rep.colorAt(x: w / 2, y: h - 2) else { return nil }
        return (top.alphaComponent, bottom.alphaComponent)
    }

    /// Drags the column's edge by `dx` (or double-clicks it).
    private func dragEdge(_ dx: CGFloat, doubleClick: Bool = false) {
        let h = controller.tabColumnHandle
        let r = rect(h)
        let start = NSPoint(x: r.midX, y: r.midY)
        if !doubleClick {
            for f in [0.5, 1.0] as [CGFloat] {
                if let e = mouse(.leftMouseDragged, NSPoint(x: start.x + dx * f, y: start.y)) { NSApp.postEvent(e, atStart: false) }
            }
            if let up = mouse(.leftMouseUp, NSPoint(x: start.x + dx, y: start.y)) { NSApp.postEvent(up, atStart: false) }
        }
        guard let down = NSEvent.mouseEvent(with: .leftMouseDown, location: start, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                            windowNumber: controller.window?.windowNumber ?? 0, context: nil, eventNumber: 0,
                                            clickCount: doubleClick ? 2 : 1, pressure: 1) else { return }
        h.mouseDown(with: down)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
    }

    private func resizing() {
        let std = BrowserWindowController.tabColumnWidth
        let realWidth = UserDefaults.standard.object(forKey: VerticalTabsSetting.widthKey).map { "\($0)" }
        check(abs(rect(controller.tabColumnHandle).maxX - rect(controller.tabColumn).maxX) < 0.5 && controller.tabColumnHandle.accessibilityRole() == .splitter,
              "the column's right edge is a handle (a splitter for VoiceOver)")
        dragEdge(60)
        let col = rect(controller.tabColumn), page = rect(controller.webContainer)
        check(abs(col.width - (std + 60)) < 0.5 && abs(page.minX - col.maxX) < 0.5 && VerticalTabsSetting.width == Double(std + 60),
              "dragging the edge 60 pt right widens the column, the page follows (\(col.width), page at \(page.minX))")
        if let b = controller.tabButtons.first { check(rect(b).width > std + 20, "the rows widen with it (\(rect(b).width))") }
        dragEdge(-140) // to 140 pt: above the snap point, held at the minimum
        check(abs(rect(controller.tabColumn).width - CGFloat(TabColumnWidth.minimum)) < 0.5, "never narrower than \(Int(TabColumnWidth.minimum)) pt")
        dragEdge(900)
        check(abs(rect(controller.tabColumn).width - CGFloat(TabColumnWidth.maximum)) < 0.5, "never wider than \(Int(TabColumnWidth.maximum)) pt")
        let w3 = BrowserWindowController(initialURL: url(41))
        w3.window?.contentView?.layoutSubtreeIfNeeded()
        check(abs(w3.tabColumn.frame.width - CGFloat(TabColumnWidth.maximum)) < 0.5, "a new window opens at the width set (\(w3.tabColumn.frame.width))")
        dragEdge(0, doubleClick: true)
        w3.window?.contentView?.layoutSubtreeIfNeeded()
        check(abs(rect(controller.tabColumn).width - std) < 0.5 && abs(w3.tabColumn.frame.width - std) < 0.5,
              "a double-click on the edge brings the standard width back, in every window")
        _ = controller.tabColumnHandle.accessibilityPerformIncrement()
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        check(abs(rect(controller.tabColumn).width - (std + 20)) < 0.5, "VoiceOver's increment widens it by 20 pt")
        _ = controller.tabColumnHandle.accessibilityPerformDecrement()
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        check(abs(rect(controller.tabColumn).width - std) < 0.5, "and decrement narrows it back")
        w3.tabs.forEach { w3.close($0, remember: false) }
        check(UserDefaults.standard.object(forKey: VerticalTabsSetting.widthKey).map { "\($0)" } == realWidth,
              "a test session never writes the real width")
    }

    /// View ▸ Collapse Tab Column (⌃⌘S), the foot's button, and a drag past
    /// the snap point: one letter per tab, the page gets the room.
    private func collapsing() {
        let realCollapsed = UserDefaults.standard.object(forKey: VerticalTabsSetting.collapsedKey).map { "\($0)" }
        guard let item = menuItem(#selector(BrowserWindowController.toggleTabColumnCollapsed(_:))), let action = item.action else {
            check(false, "View ▸ Collapse Tab Column"); return
        }
        _ = controller.validateMenuItem(item)
        check(item.title == "Collapse Tab Column" && item.menu?.title == "View" && item.keyEquivalent == "s"
              && item.keyEquivalentModifierMask == [.command, .control], "View ▸ Collapse Tab Column, ⌃⌘S")
        if let ctx = contextItem(controller.tabColumn.menu) {
            check(controller.validateMenuItem(ctx) && !ctx.isHidden, "the column's right-click menu has Collapse Tab Column")
        } else { check(false, "the column's right-click menu has Collapse Tab Column") }
        VerticalTabsSetting.width = 300
        NSApp.sendAction(action, to: controller, from: item)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        _ = controller.validateMenuItem(item)
        let col = rect(controller.tabColumn), page = rect(controller.webContainer)
        check(VerticalTabsSetting.isCollapsed && abs(col.width - CGFloat(TabColumnWidth.collapsed)) < 0.5 && abs(page.minX - col.maxX) < 0.5,
              "collapsed: the column is \(Int(TabColumnWidth.collapsed)) pt, the page starts right of it (\(col.width), \(page.minX))")
        check(item.title == "Expand Tab Column", "the item now says Expand Tab Column")
        if let t1 = tab(1), let b = button(t1) {
            check(b.title == TabPinning.label(title: t1.displayTitle, host: t1.url?.host) && b.title.count == 1 && b.alignment == .center && b.accessibilityLabel() == t1.displayTitle,
                  "a row is one letter, its VoiceOver label the full title (\(b.title))")
            check(b.toolTip?.hasPrefix(t1.displayTitle) == true, "its tooltip gives the title")
        }
        if let t5 = tab(5), let b = button(t5) {
            check(b.title.count == 1 && b.accessibilityLabel()?.hasSuffix(", pinned") == true, "the pinned tab too, still said pinned")
        }
        let rows = controller.tabButtons.map(rect)
        check(rows.allSatisfy { $0.width <= CGFloat(TabColumnWidth.collapsed) }, "every row fits the collapsed column")
        check(controller.tabColumnNewTab.imagePosition == .imageOnly && controller.tabColumnFoot.orientation == .vertical
              && rect(controller.tabColumnNewTab).maxX <= col.maxX + 0.5 && rect(controller.tabColumnCollapseButton).maxX <= col.maxX + 0.5,
              "the foot is icons, stacked, inside the column")
        let w4 = BrowserWindowController(initialURL: url(42))
        w4.window?.contentView?.layoutSubtreeIfNeeded()
        check(abs(w4.tabColumn.frame.width - CGFloat(TabColumnWidth.collapsed)) < 0.5 && w4.tabColumnCompact, "a new window opens collapsed too")
        w4.tabs.forEach { w4.close($0, remember: false) }
        privateFoot()
        shootCollapsed { [self] in collapsing2(item: item, action: action, realCollapsed: realCollapsed) }
    }

    /// A private window's foot (New Tab, the Private badge, the fold
    /// button): at the minimum width the button is whole, collapsed the
    /// three icons are stacked inside the foot, none overlapping.
    private func privateFoot() {
        let wasCollapsed = VerticalTabsSetting.isCollapsed, wasWidth = VerticalTabsSetting.width
        VerticalTabsSetting.setColumn(width: TabColumnWidth.minimum, collapsed: false)
        let p = BrowserWindowController(initialURL: url(43), mode: .private)
        p.window?.contentView?.layoutSubtreeIfNeeded()
        func r(_ v: NSView) -> NSRect { v.convert(v.bounds, to: nil) }
        let col = r(p.tabColumn), fold = r(p.tabColumnCollapseButton), badge = r(p.tabColumnPrivateBadge)
        check(!p.tabColumnPrivateBadge.isHidden && fold.width >= p.tabColumnCollapseButton.intrinsicContentSize.width - 0.5
              && fold.maxX <= col.maxX + 0.5 && badge.maxX <= fold.minX + 0.5,
              "a private window at \(Int(TabColumnWidth.minimum)) pt: badge and fold button whole, inside the column (fold \(fold), badge \(badge))")
        VerticalTabsSetting.isCollapsed = true
        p.window?.contentView?.layoutSubtreeIfNeeded()
        let foot = r(p.tabColumnFoot)
        let items = [p.tabColumnNewTab, p.tabColumnPrivateBadge, p.tabColumnCollapseButton].map(r)
        let inside = items.allSatisfy { foot.insetBy(dx: -3, dy: -3).contains($0) /* a button's frame runs past its alignment rect */ }
        let apart = zip(items, items.dropFirst()).allSatisfy { !$0.intersects($1) }
        check(inside && apart && p.tabColumnPrivateBadge.attributedStringValue.length == 1,
              "collapsed, the private foot is three icons, stacked, apart, inside the foot (\(items), foot \(foot))")
        p.tabs.forEach { p.close($0, remember: false) }
        VerticalTabsSetting.setColumn(width: wasWidth, collapsed: wasCollapsed)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
    }

    private func contextItem(_ m: NSMenu?) -> NSMenuItem? {
        m?.items.first { $0.action == #selector(BrowserWindowController.toggleTabColumnCollapsed(_:)) }
    }

    private func shootCollapsed(then: @escaping () -> Void) { after(0.6) { [self] in shoot("-collapsed", then: then) } }

    private func collapsing2(item: NSMenuItem, action: Selector, realCollapsed: String?) {
        // The foot's button opens it, at the width it had.
        controller.tabColumnCollapseButton.performClick(nil)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        check(!VerticalTabsSetting.isCollapsed && abs(rect(controller.tabColumn).width - 300) < 0.5, "the foot's button expands it to the width it had (\(rect(controller.tabColumn).width))")
        if let t1 = tab(1), let b = button(t1) { check(b.title == t1.displayTitle && b.alignment == .left, "titles are back") }
        // A drag past the snap point shuts it; a drag right opens it.
        dragEdge(CGFloat(TabColumnWidth.collapseBelow) - 300 - 10)
        check(VerticalTabsSetting.isCollapsed && abs(rect(controller.tabColumn).width - CGFloat(TabColumnWidth.collapsed)) < 0.5
              && VerticalTabsSetting.width == 300, "dragging the edge past \(Int(TabColumnWidth.collapseBelow)) pt snaps it shut, the width kept")
        dragEdge(20)
        check(VerticalTabsSetting.isCollapsed, "a small drag right leaves it shut")
        dragEdge(150)
        check(!VerticalTabsSetting.isCollapsed && abs(rect(controller.tabColumn).width - CGFloat(TabColumnWidth.collapsed + 150)) < 0.5,
              "a real drag right opens it where the pointer is (\(rect(controller.tabColumn).width))")
        // VoiceOver: one decrement below the minimum shuts it, one increment opens it.
        VerticalTabsSetting.width = TabColumnWidth.minimum
        _ = controller.tabColumnHandle.accessibilityPerformDecrement()
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        check(VerticalTabsSetting.isCollapsed && controller.tabColumnHandle.accessibilityValue() as? Int == Int(TabColumnWidth.collapsed),
              "VoiceOver's decrement at the minimum collapses it")
        _ = controller.tabColumnHandle.accessibilityPerformIncrement()
        check(!VerticalTabsSetting.isCollapsed, "and increment expands it")
        // Collapsed, back to the top and then to the side again: still collapsed.
        NSApp.sendAction(action, to: controller, from: item)
        VerticalTabsSetting.isOn = false
        check(!controller.validateMenuItem(item) && controller.tabRow.map(controller.tabStrip.isDescendant(of:)) == true
              && controller.tabButtons.compactMap { $0 as? TabButton }.contains { $0.title.count > 2 },
              "with the tabs at the top the item is off and the strip shows titles")
        if let ctx = contextItem(controller.tabRow?.menu) {
            _ = controller.validateMenuItem(ctx)
            check(ctx.isHidden, "the strip's right-click menu leaves Collapse Tab Column out")
        } else { check(false, "the strip's right-click menu leaves Collapse Tab Column out") }
        VerticalTabsSetting.isOn = true
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        check(abs(rect(controller.tabColumn).width - CGFloat(TabColumnWidth.collapsed)) < 0.5 && controller.tabColumnCompact,
              "back on the side it is still collapsed")
        // Expanded while the tabs are at the top: the column opens when they come back.
        VerticalTabsSetting.isOn = false
        VerticalTabsSetting.isCollapsed = false
        VerticalTabsSetting.isOn = true
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        check(!controller.tabColumnCompact && abs(rect(controller.tabColumn).width - CGFloat(VerticalTabsSetting.width)) < 0.5
              && controller.tabButtons.compactMap { $0 as? TabButton }.allSatisfy { $0.alignment == .left },
              "expanded while at the top: back on the side it is open, with titles")
        // Double-click: standard width, open.
        dragEdge(0, doubleClick: true)
        check(!VerticalTabsSetting.isCollapsed && abs(rect(controller.tabColumn).width - BrowserWindowController.tabColumnWidth) < 0.5,
              "a double-click on the edge opens it at the standard width")
        check(UserDefaults.standard.object(forKey: VerticalTabsSetting.collapsedKey).map { "\($0)" } == realCollapsed,
              "a test session never writes the real collapsed setting")
        backToTop()
    }

    private func backToTop() {
        guard let item = menuItem(#selector(BrowserWindowController.toggleVerticalTabs(_:))), let action = item.action else { return finish() }
        let before = order
        NSApp.sendAction(action, to: controller, from: item)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        _ = controller.validateMenuItem(item)
        check(!VerticalTabsSetting.isOn && item.title == "Show Tabs Vertically", "Show Tabs at the Top turns it off")
        check(controller.tabAxis == .horizontal && controller.tabColumn.isHidden && controller.tabRow?.isHidden == false
              && controller.tabRow.map(controller.tabStrip.isDescendant(of:)) == true, "the strip is back across the top")
        let page = rect(controller.webContainer)
        check(page.minX == 0, "the page takes the full width again")
        let rows = controller.tabButtons.map(rect)
        check(zip(rows, rows.dropFirst()).allSatisfy { $0.maxX <= $1.minX + 0.5 } && order == before,
              "tabs run left to right, same order")
        if let t5 = tab(5), let b = button(t5) {
            check(b.title.count <= 2 && b.title != t5.displayTitle, "the pinned tab is one letter again (\(b.title))")
        }
        check(UserDefaults.standard.object(forKey: VerticalTabsSetting.key).map { "\($0)" } == realDefault.map { "\($0)" },
              "the real setting is still untouched")
        after(0.5) { [self] in shoot("-top") { [self] in finish() } }
    }

    private func shoot(_ suffix: String, then: @escaping () -> Void) {
        let url = URL(fileURLWithPath: output.deletingPathExtension().path + suffix + ".png")
        SelfTest.writeWindowPNG(of: controller, to: url) { error in
            if let error { print("verticaltabs-test: screenshot failed \(error)") } else { print("verticaltabs-test: wrote \(url.path)") }
            then()
        }
    }

    private func finish() {
        print("verticaltabs-test: \(failures == 0 ? "ALL PASS" : "\(failures) FAILED")")
        let code: Int32 = failures == 0 ? 0 : 1
        DispatchQueue.main.async { exit(code) }
    }

    private func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }
}
