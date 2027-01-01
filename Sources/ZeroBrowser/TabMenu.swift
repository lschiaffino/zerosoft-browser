import AppKit
import BrowserCore

/// A tab in the tab strip: right-click (or ⌃-click) shows the tab's menu,
/// like Safari's and Chrome's.
final class TabButton: NSButton {
    weak var tab: Tab?
    weak var controller: BrowserWindowController?
    /// Its tab group's color: a line under the tab in the strip, a bar at
    /// the row's left in the column (Chrome's mark for a group's tabs).
    var groupColor: NSColor? { didSet { needsDisplay = true } }
    var groupMarkVertical = false

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let groupColor else { return }
        groupColor.setFill()
        let b = bounds
        let r = groupMarkVertical ? NSRect(x: b.minX + 1, y: b.minY + 4, width: 3, height: b.height - 8)
                                  : NSRect(x: b.minX + 6, y: isFlipped ? b.maxY - 3 : b.minY + 1, width: b.width - 12, height: 2)
        NSBezierPath(roundedRect: r, xRadius: 1, yRadius: 1).fill()
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let tab, let controller else { return nil }
        return controller.tabMenu(for: tab)
    }

    /// As in Safari and Chrome, a tab is shown on mouse down; holding and
    /// moving drags it along the strip, live, until the button is released.
    /// ⌃-click (the tab menu) and double clicks keep NSButton's handling.
    override func mouseDown(with event: NSEvent) {
        guard let tab, let controller, let window, event.clickCount == 1,
              !event.modifierFlags.contains(.control) else { return super.mouseDown(with: event) }
        // Clicking the tab in front changes nothing (an address being typed stays).
        if tab !== controller.current { controller.select(tab) } // re-renders the strip: this button leaves it
        withExtendedLifetime(self) { controller.trackTabDrag(tab, from: event, in: window) }
    }

    /// Reached with the keyboard (Full Keyboard Access): a tab scrolled out
    /// of the strip comes into view, as a focused control should.
    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        // A click focuses the button first (with Full Keyboard Access on):
        // clicking the tab in front must not move the strip under the pointer.
        if ok, NSApp.currentEvent?.type != .leftMouseDown { controller?.revealFocusedTabButton(self) }
        return ok
    }

    /// VoiceOver moving onto a tab asks for AXScrollToVisible: the strip
    /// scrolls to it (otherwise VoiceOver would read a tab no one can see).
    override func accessibilityPerformAction(_ action: NSAccessibility.Action) {
        // Not laid out yet: AppKit's own handling instead.
        if action.rawValue == "AXScrollToVisible", let controller, controller.revealFocusedTabButton(self) { return }
        super.accessibilityPerformAction(action)
    }
}

extension BrowserWindowController {
    /// Follows the pointer until the mouse button goes up. Escape puts the
    /// tab back next to the tab it was after and ignores the rest of the
    /// drag. Dragged well above or below the strip (`TabReorder.isTearOff`),
    /// the tab looks lifted (dimmed) and stops reordering; let go there and
    /// it moves to a new window at the pointer, page still running (only
    /// where Move Tab to New Window is allowed). Over another normal
    /// window's tab strip, that strip shows where the tab would land (an
    /// insertion bar); let go there and the tab moves into that window (a
    /// window's only tab too: its window then closes). The loop also ends if the button is no longer down (the
    /// release went elsewhere), a sheet appears or the window goes away.
    func trackTabDrag(_ tab: Tab, from down: NSEvent, in window: NSWindow) {
        guard let start = tabs.firstIndex(where: { $0 === tab }) else { return }
        // A neighbour, not an index: a page may close a tab meanwhile.
        let leftNeighbour = start > 0 ? tabs[start - 1] : nil
        let origin = down.locationInWindow
        var dragging = false, cancelled = false, moved = false, outside = false, released = false
        var lastPointer = origin
        draggedTabStartGroup = (tab, tab.groupID)
        defer { draggedTabStartGroup = nil }
        var target: BrowserWindowController?
        func setTarget(_ t: BrowserWindowController?, at screen: NSPoint) {
            if t !== target { target?.showDropMarker(nil) }
            target = t
            t?.showDropMarker(t?.insertionIndex(for: tab, atScreen: screen))
        }
        defer { target?.showDropMarker(nil) }
        while window.isVisible, window.attachedSheet == nil {
            guard let e = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp, .keyDown],
                                           until: Date(timeIntervalSinceNow: 0.1), inMode: .eventTracking, dequeue: true) else {
                if NSEvent.pressedMouseButtons & 1 == 0 { break }
                // Held still at the edge of a long column or strip: keep scrolling, keep moving.
                if dragging, !cancelled, !outside {
                    autoscrollTabs(atWindowPoint: lastPointer)
                    if dragTab(tab, toWindowPoint: lastPointer) { moved = true }
                } else if dragging, !cancelled, let t = target {
                    // Held at an end of another window's strip: that one
                    // scrolls. Only while it can still take the tab; else
                    // the target stays as shown, so letting go there beeps
                    // (never a surprise new window).
                    let screen = window.convertPoint(toScreen: lastPointer)
                    if dropTarget(atScreen: screen, for: tab) === t {
                        t.autoscrollTabs(atScreenPoint: screen)
                        setTarget(t, at: screen)
                    }
                }
                continue
            }
            if e.type == .leftMouseUp { released = true; lastPointer = e.locationInWindow; break }
            if e.type == .keyDown {
                if e.keyCode == 53, !cancelled { // Escape
                    cancelled = true
                    outside = false
                    setTarget(nil, at: .zero)
                    liftTabButton(tab, false)
                    putBack(tab, after: leftNeighbour)
                }
                continue
            }
            if cancelled { continue }
            let p = e.locationInWindow
            lastPointer = p
            if !dragging {
                guard TabReorder.isDrag(dx: p.x - origin.x, dy: p.y - origin.y) else { continue }
                dragging = true
            }
            // Over another window's strip: lifted from this one, shown landing there.
            let screen = window.convertPoint(toScreen: p)
            let over = dropTarget(atScreen: screen, for: tab)
            // Near an end of that window's strip, it scrolls to its hidden tabs.
            over?.autoscrollTabs(atScreenPoint: screen)
            setTarget(over, at: screen)
            let strip = tabAreaInWindow
            let away = over != nil || (canMoveToNewWindow(tab)
                && tabAxis.isTearOff(x: Double(p.x), y: Double(p.y),
                                     strip: (Double(strip.minX), Double(strip.minY), Double(strip.maxX), Double(strip.maxY))))
            if away != outside { outside = away; liftTabButton(tab, away) }
            if outside { continue }
            autoscrollTabs(atWindowPoint: p)
            if dragTab(tab, toWindowPoint: p) { moved = true }
        }
        liftTabButton(tab, false)
        let wasOverWindow = target != nil
        setTarget(nil, at: .zero)
        // Only a real release out there moves the tab (not a lost mouse-up or a sheet).
        // Where it is let go decides (and whether it's still allowed: the
        // page may have closed a tab meanwhile, the other window gone).
        if outside, released, !cancelled {
            let screen = window.convertPoint(toScreen: lastPointer)
            if let to = dropTarget(atScreen: screen, for: tab) {
                move(tab, to: to, at: to.insertionIndex(for: tab, atScreen: screen))
                return
            }
            // It was shown landing in a window that can't take it any more
            // (a sheet came up there): it stays, never a surprise new window.
            if wasOverWindow { NSSound.beep(); return }
        }
        if outside, released, !cancelled, canMoveToNewWindow(tab) {
            moveToNewWindow(tab, tornOffAt: window.convertPoint(toScreen: lastPointer))
            return
        }
        if moved, !cancelled { announcePlace(of: tab) }
    }

    /// The topmost window at a screen point, any app's (the window server's
    /// answer). Replaced by --reorder-test: a headless session's windows
    /// sit under other apps' windows, as the app is never active there.
    static var windowNumberAt: (NSPoint) -> Int = { NSWindow.windowNumber(at: $0, belowWindowWithWindowNumber: 0) }

    /// The browser window under a screen point, if it is another normal
    /// window this tab may move into and the point is on (or just below)
    /// its tab strip (the strip is the window's top edge). The topmost
    /// window there on the current Space decides, whatever app it belongs
    /// to: a window covering the other one (this one, Settings, another
    /// app's) hides its strip; a window on another Space or minimized is
    /// never a target.
    func dropTarget(atScreen p: NSPoint, for tab: Tab) -> BrowserWindowController? {
        guard let app = NSApp.delegate as? AppDelegate else { return nil }
        let number = Self.windowNumberAt(p)
        guard let wc = app.windows.first(where: { $0.window?.windowNumber == number }), let w = wc.window,
              w.isVisible, w.isOnActiveSpace, !w.isMiniaturized, wc !== self, canMove(tab, to: wc) else { return nil }
        let strip = w.convertToScreen(wc.tabAreaInWindow)
        return wc.tabAxis.isOverStrip(x: Double(p.x), y: Double(p.y),
                                      strip: (Double(strip.minX), Double(strip.minY), Double(strip.maxX), Double(strip.maxY))) ? wc : nil
    }

    /// Where a tab from another window lands in this strip when let go at
    /// a screen point.
    func insertionIndex(for tab: Tab, atScreen p: NSPoint) -> Int {
        let q = window.map { $0.convertPoint(fromScreen: p) } ?? .zero
        if tabButtons.count != tabs.count { renderTabs() }
        let at = TabReorder.insertionIndex(pointerX: tabAxis.along(x: Double(q.x), y: Double(q.y)), frames: tabFramesInWindow(), pinned: tabs.map(\.isPinned),
                                           isPinned: tab.isPinned)
        // Never in the middle of a collapsed group (it would vanish there); the bar shows the same place.
        return TabGroups.outsideCollapsed(at, groups: tabs.map(\.groupID), collapsed: collapsedGroupIDs, own: nil)
    }

    /// The insertion bar before the tab at `index` (after the last one at
    /// the end); nil removes it.
    func showDropMarker(_ index: Int?) {
        guard let index, let content = window?.contentView else {
            dropMarker?.removeFromSuperview(); dropMarker = nil
            return
        }
        let frames = tabFramesInWindow()
        let strip = tabStripView.convert(tabStripView.bounds, to: nil)
        let start = tabAxis.alongRange(minX: Double(strip.minX), minY: Double(strip.minY), maxX: Double(strip.maxX), maxY: Double(strip.maxY)).minX
        // Along the tabs: just before tab `index`, or past the last one.
        let at = index < frames.count ? frames[index].minX - (tabAxis == .vertical ? 1 : 2)
            : (frames.last.map { $0.maxX + (tabAxis == .vertical ? 1 : 2) } ?? start)
        dropMarkerShownForTest += 1
        let marker = dropMarker ?? {
            let v = NSView()
            v.wantsLayer = true
            v.setAccessibilityElement(false)
            content.addSubview(v)
            dropMarker = v
            return v
        }()
        defer { onDropMarkerForTest?() }
        marker.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        // A bar across the strip, or a line across the column.
        let bar = tabAxis == .horizontal ? NSRect(x: CGFloat(at) - 1, y: strip.minY, width: 2, height: strip.height)
            : NSRect(x: strip.minX, y: CGFloat(-at) - 1, width: strip.width, height: 2)
        marker.frame = content.convert(bar, from: nil)
        // A place scrolled out of view isn't drawn over the toolbar, the
        // column's foot, or the window buttons and New Tab beside the strip.
        // Across the top, the place beside a tab cut at an end is drawn
        // just inside that end (TabStripScroll.markerX).
        let area = tabAreaInWindow
        if tabAxis == .horizontal {
            let x = TabStripScroll.markerX(Double(bar.midX), visibleMinX: Double(area.minX), visibleMaxX: Double(area.maxX))
            if let x { marker.frame = content.convert(NSRect(x: CGFloat(x) - 1, y: strip.minY, width: 2, height: strip.height), from: nil) }
            marker.isHidden = x == nil
        } else {
            marker.isHidden = !area.insetBy(dx: 0, dy: -2).contains(NSPoint(x: bar.midX, y: bar.midY))
        }
    }

    /// The dragged tab looks lifted while it would tear off.
    private func liftTabButton(_ tab: Tab, _ lifted: Bool) {
        liftedTab = lifted ? tab : nil
        tabButtons.first { ($0 as? TabButton)?.tab === tab }?.alphaValue = lifted ? 0.45 : 1
        onTabLiftForTest?(tab, lifted)
    }

    /// Escape during a drag: right after `neighbour` (first in its range
    /// when there was none, or it has closed since).
    private func putBack(_ tab: Tab, after neighbour: Tab?) {
        guard let i = tabs.firstIndex(where: { $0 === tab }) else { return }
        let others = tabs.filter { $0 !== tab }
        let to = neighbour.flatMap { n in others.firstIndex { $0 === n }.map { $0 + 1 } } ?? 0
        moveTab(at: i, to: to) // clamped to the tab's range
    }

    /// One step of a drag: the tab takes the place under the pointer.
    /// Returns whether it moved.
    @discardableResult
    func dragTab(_ tab: Tab, toWindowPoint p: NSPoint) -> Bool {
        guard let i = tabs.firstIndex(where: { $0 === tab }) else { return false }
        // A tab opened in the background meanwhile may not be drawn yet.
        if tabButtons.count != tabs.count { renderTabs() }
        guard let to = TabReorder.dropIndex(dragging: i, pointerX: tabAxis.along(x: Double(p.x), y: Double(p.y)), frames: tabFramesInWindow(),
                                            pinned: tabs.map(\.isPinned)), to != i else { return false }
        moveTab(at: i, to: to)
        tabDragMovesForTest += 1
        return true
    }

    /// Each tab button's extent along the tabs (`TabStripAxis.alongRange`:
    /// left and right edges in a strip, top and bottom ones in a column),
    /// in window coordinates, in tab order.
    func tabFramesInWindow() -> [(minX: Double, maxX: Double)] {
        // Across the top the strip's width comes from its scroller (the
        // row's width or its tabs'), so the layout starts there.
        (tabAxis == .horizontal ? tabStripScroll : tabStripView).layoutSubtreeIfNeeded()
        // A collapsed group's hidden tabs take its chip's extent (the pointer
        // past the chip's middle is past them), those after the group's tab
        // in front a point at that tab's far edge: in order along the strip,
        // so a press on the front tab doesn't move it.
        var chip: TabGroupChip?
        var shown: (minX: Double, maxX: Double)?
        var out: [(minX: Double, maxX: Double)] = []
        func extent(_ v: NSView) -> (minX: Double, maxX: Double) {
            let r = v.convert(v.bounds, to: nil)
            return tabAxis.alongRange(minX: Double(r.minX), minY: Double(r.minY), maxX: Double(r.maxX), maxY: Double(r.maxY))
        }
        for v in tabStrip.arrangedSubviews {
            if let c = v as? TabGroupChip { chip = c; shown = nil; continue }
            guard let b = v as? NSButton else { continue }
            let inRun = chip != nil && (b as? TabButton)?.tab?.groupID == chip?.id
            if !inRun { chip = nil; shown = nil }
            if b.isHidden, let chip {
                out.append(shown.map { ($0.maxX, $0.maxX) } ?? extent(chip))
            } else {
                let e = extent(b)
                if inRun { shown = e }
                out.append(e)
            }
        }
        return out
    }

    /// VoiceOver: "Title, tab 3 of 7", on the window (tab buttons are rebuilt often).
    func announcePlace(of tab: Tab) {
        guard let text = placeAnnouncement(of: tab) else { return }
        NSAccessibility.post(element: window ?? NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    /// What `announcePlace` says, counted among the tabs the strip shows (a
    /// collapsed group's hidden ones aren't there for VoiceOver either).
    func placeAnnouncement(of tab: Tab) -> String? {
        guard let i = tabs.firstIndex(where: { $0 === tab }) else { return nil }
        let place = TabGroups.shownPlace(i, hidden: hiddenTabs())
        return "\(tab.displayTitle), tab \(place.position) of \(place.count)"
    }

    func canMoveCurrentTab(by offset: Int) -> Bool {
        guard let cur = current, let i = tabs.firstIndex(where: { $0 === cur }) else { return false }
        return currentTabStep(from: i, by: offset) != nil
    }

    /// Move Tab Left / Right's place for the tab at `i`: a collapsed
    /// group's hidden tabs are passed all at once.
    private func currentTabStep(from i: Int, by offset: Int) -> Int? {
        guard let to = TabReorder.step(i, by: offset, pinned: tabs.map(\.isPinned)) else { return nil }
        return TabGroups.stepOverHidden(from: i, to: to, hidden: hiddenTabs())
    }

    /// Window ▸ Move Tab Left (⌃⇧PageUp).
    @objc func moveTabLeft(_ sender: Any?) { moveCurrentTab(by: -1) }
    /// Window ▸ Move Tab Right (⌃⇧PageDown).
    @objc func moveTabRight(_ sender: Any?) { moveCurrentTab(by: 1) }

    func moveCurrentTab(by offset: Int) {
        guard let cur = current, let i = tabs.firstIndex(where: { $0 === cur }),
              let to = currentTabStep(from: i, by: offset) else { NSSound.beep(); return }
        moveTab(at: i, to: to)
        announcePlace(of: cur)
    }
}

/// A Move Tab to Window menu item's tab and window (weak: the menu may
/// outlive either).
final class TabMoveChoice: NSObject {
    weak var tab: Tab?
    weak var window: BrowserWindowController?
    init(tab: Tab, window: BrowserWindowController) {
        self.tab = tab
        self.window = window
    }
}

extension BrowserWindowController {
    /// Reload Tab, Duplicate Tab, Mute / Unmute Tab, Pin / Unpin Tab, Move Tab to New Window, Close Tab, Close Other Tabs, Close Tabs to
    /// the Right. Built when shown, so it always matches the strip.
    func tabMenu(for tab: Tab) -> NSMenu {
        let menu = NSMenu(title: "Tab")
        menu.autoenablesItems = false
        let i = tabs.firstIndex { $0 === tab } ?? 0
        func add(_ title: String, _ action: Selector, enabled: Bool = true) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = tab
            item.isEnabled = enabled
        }
        add("Reload Tab", #selector(tabMenuReload(_:)))
        add("Duplicate Tab", #selector(tabMenuDuplicate(_:)))
        add(tab.audio.menuTitle, #selector(tabMenuToggleMute(_:)))
        add(tab.isPinned ? "Unpin Tab" : "Pin Tab", #selector(tabMenuTogglePin(_:)))
        addGroupItems(to: menu, for: tab)
        add("Move Tab to New Window", #selector(tabMenuMoveToNewWindow(_:)), enabled: canMoveToNewWindow(tab))
        // Move Tab to Window ▸ each other window it can go into (as in Chrome);
        // greyed out when there is none.
        let targets = windowsToMove(tab)
        let into = menu.addItem(withTitle: "Move Tab to Window", action: nil, keyEquivalent: "")
        let list = NSMenu(title: "Move Tab to Window")
        list.autoenablesItems = false
        for wc in targets {
            let item = list.addItem(withTitle: TabReorder.windowMenuTitle(frontTitle: wc.current?.displayTitle ?? "", tabCount: wc.tabs.count),
                                    action: #selector(tabMenuMoveToWindow(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = TabMoveChoice(tab: tab, window: wc)
        }
        into.submenu = list
        into.isEnabled = !targets.isEmpty
        menu.addItem(.separator())
        add("Close Tab", #selector(tabMenuClose(_:)))
        let pinned = tabs.map(\.isPinned)
        add("Close Other Tabs", #selector(tabMenuCloseOthers(_:)), enabled: !TabPinning.others(keeping: i, pinned: pinned).isEmpty)
        add("Close Tabs to the Right", #selector(tabMenuCloseRight(_:)), enabled: !TabPinning.toTheRight(of: i, pinned: pinned).isEmpty)
        return menu
    }

    /// The menu's tab, if it is still in this window.
    private func menuTab(_ sender: Any?) -> Tab? {
        guard let tab = (sender as? NSMenuItem)?.representedObject as? Tab, tabs.contains(where: { $0 === tab }) else { return nil }
        return tab
    }

    /// Shows the tab and loads it again. A sleeping tab, or a background tab
    /// whose process died, already reloads by being shown: stopping that load
    /// (reload toggles to stop while loading) would leave it blank.
    @objc func tabMenuReload(_ sender: Any?) {
        guard let tab = menuTab(sender) else { return }
        let reloadsWhenShown = tab !== current && (tab.isSuspended || tab.reloadOnSelect)
        if tab !== current { select(tab) }
        if reloadsWhenShown { return }
        // Already loading: leave that load alone. ⌘R would stop it, and
        // WebKit's reload() would reload the page still on screen instead
        // (re-sending a form result). Crashed or frozen: ⌘R's own paths.
        if tab.crashNotice == nil, !tab.unresponsive.isUnresponsive, tab.liveWebView?.isLoading == true { return }
        reload(nil)
    }

    @objc func tabMenuTogglePin(_ sender: Any?) {
        guard let tab = menuTab(sender) else { return }
        setPinned(tab, !tab.isPinned)
    }

    /// The other open windows this tab can move into, oldest first.
    func windowsToMove(_ tab: Tab) -> [BrowserWindowController] {
        guard let app = NSApp.delegate as? AppDelegate else { return [] }
        return app.windows.filter { $0 !== self && !$0.tabs.isEmpty && canMove(tab, to: $0) }
    }

    /// Move Tab to Window ▸ a window: the live page moves to the end of its
    /// strip (a pinned tab to the end of its pinned block) and is shown there.
    @objc func tabMenuMoveToWindow(_ sender: Any?) {
        guard let choice = (sender as? NSMenuItem)?.representedObject as? TabMoveChoice,
              let tab = choice.tab, let to = choice.window, tabs.contains(where: { $0 === tab }) else { return }
        move(tab, to: to)
    }

    /// Window ▸ Merge All Windows, as in Safari: every tab of the other
    /// normal windows moves into this one, live, window by window in order
    /// (pinned tabs into the pinned block); the emptied windows close. The
    /// tab in front stays in front. Private windows keep their tabs (their
    /// stores are their own), and so does a window showing a sheet.
    var canMergeAllWindows: Bool {
        guard mode.keepsWebsiteData, window?.attachedSheet == nil, let app = NSApp.delegate as? AppDelegate else { return false }
        return app.windows.contains { other in other !== self && other.tabs.contains { other.canMove($0, to: self) } }
    }

    @objc func mergeAllWindows(_ sender: Any?) {
        guard canMergeAllWindows, let app = NSApp.delegate as? AppDelegate else { NSSound.beep(); return }
        let front = current
        var merged = 0
        for other in app.windows where other !== self {
            // Its groups come along, each as a new group here (names,
            // colors and collapsed state kept; a new id, so two windows'
            // groups never mix).
            var groups: [UUID: Tab.ClosedGroup] = [:]
            for (id, info) in other.tabGroups { groups[id] = Tab.ClosedGroup(id: UUID(), info: info) }
            let front = other.current
            // The tab that follows its tab in front, for putting that one back in its place.
            let next = front.flatMap { f in other.tabs.firstIndex { $0 === f } }.flatMap { i in
                other.tabs[(i + 1)...].first { $0.isPinned == front?.isPinned && other.canMove($0, to: self) }
            }
            // Its tab in front goes last: while it is there, no other tab
            // is shown in its place (showing one would wake it, if asleep).
            let order = other.tabs.filter { $0 !== front } + other.tabs.filter { $0 === front }
            for tab in order where other.canMove(tab, to: self) {
                let at = tab === front ? next.flatMap { n in tabs.firstIndex { $0 === n } } : nil
                if other.move(tab, to: self, at: at, select: false, group: tab.groupID.flatMap { groups[$0] }) { merged += 1 }
            }
        }
        if let front, current !== front, tabs.contains(where: { $0 === front }) { select(front) }
        guard merged > 0 else { return }
        NSAccessibility.post(element: window ?? NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: "\(merged) \(merged == 1 ? "tab" : "tabs") merged, \(tabs.count) in this window",
                                        .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    @objc func tabMenuMoveToNewWindow(_ sender: Any?) {
        guard let tab = menuTab(sender) else { return }
        moveToNewWindow(tab)
    }

    @objc func tabMenuDuplicate(_ sender: Any?) {
        guard let tab = menuTab(sender) else { return }
        duplicate(tab)
    }

    @objc func tabMenuClose(_ sender: Any?) {
        guard let tab = menuTab(sender) else { return }
        close(tab)
    }

    @objc func tabMenuCloseOthers(_ sender: Any?) {
        guard let tab = menuTab(sender) else { return }
        closeOtherTabs(keeping: tab)
    }

    @objc func tabMenuCloseRight(_ sender: Any?) {
        guard let tab = menuTab(sender), let i = tabs.firstIndex(where: { $0 === tab }) else { return }
        let doomed = TabPinning.toTheRight(of: i, pinned: tabs.map(\.isPinned)).map { tabs[$0] }
        // The tab in front stays in front unless it is one of those closing.
        let show = current.flatMap { cur in doomed.contains { $0 === cur } ? nil : cur } ?? tab
        closeTabs(doomed, showing: show)
    }

    /// File ▸ Close Other Tabs (⌥⌘W), as in Safari.
    @objc func closeOtherTabs(_ sender: Any?) {
        guard let tab = current else { return }
        closeOtherTabs(keeping: tab)
    }

    func closeOtherTabs(keeping tab: Tab) {
        guard let i = tabs.firstIndex(where: { $0 === tab }) else { return }
        let others = TabPinning.others(keeping: i, pinned: tabs.map(\.isPinned))
        guard !others.isEmpty else { NSSound.beep(); return }
        closeTabs(others.map { tabs[$0] }, showing: tab)
    }

    /// Duplicate Tab: a copy right after it, with its back/forward list, in
    /// the same window (a private window's copy stays private). A page that
    /// was the result of a form keeps only its address, so the form is never
    /// sent again.
    func duplicate(_ tab: Tab) {
        guard let i = tabs.firstIndex(where: { $0 === tab }) else { return }
        // The copy is a normal tab (after the pinned block when the original is pinned).
        var copy = tab.closedSnapshot(index: i + 1)
        copy.pinned = false
        select(makeTab(selecting: false, at: i + 1, restoring: copy))
    }

    /// Closes `doomed` (in the order given) after showing `keep`, so the
    /// window never flips through the tabs being closed. Each one can come
    /// back with ⌘⇧T; closing more than that can bring back asks first.
    func closeTabs(_ doomed: [Tab], showing keep: Tab) {
        guard !doomed.isEmpty else { return }
        let count = doomed.count
        // Held weakly while the sheet waits: a tab that closes itself
        // meanwhile (window.close()) must not live on, unseen, until then.
        let refs = doomed.map { WeakTab(tab: $0) }
        let go = { [weak self, weak keep] in
            guard let self, let keep, self.tabs.contains(where: { $0 === keep }) else { return }
            // A full-screen page leaves full screen once, before the batch,
            // so the tabs close in one pass and in order.
            let run = { [weak self, weak keep] in
                guard let self, let keep, self.tabs.contains(where: { $0 === keep }) else { return }
                if keep !== self.current { self.select(keep, fullscreenExited: true) }
                for t in refs.compactMap(\.tab) where t !== keep { self.close(t, fullscreenExited: true) }
            }
            if let shown = self.current, shown.isFullscreen { shown.exitFullscreen(then: run) } else { run() }
        }
        guard TabClosing.needsConfirmation(closing: count, reopenable: reopenableLimit) else { return go() }
        guard let window, window.attachedSheet == nil else { NSSound.beep(); return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Close \(count) tabs?"
        alert.informativeText = "Only the last \(reopenableLimit) can be reopened with Reopen Closed Tab (⇧⌘T)."
        let closeButton = alert.addButton(withTitle: "Close Tabs")
        closeButton.hasDestructiveAction = true
        let cancel = alert.addButton(withTitle: "Cancel")
        closeTabsAlert = alert
        let escape = SheetKeys.escapeCancels(alert, on: window)
        alert.beginSheetModal(for: window) { [weak self] response in
            SheetKeys.remove(escape)
            self?.closeTabsAlert = nil
            if response == .alertFirstButtonReturn { go() }
        }
        // Return is Cancel: closing many tabs is never one key away.
        closeButton.keyEquivalent = ""
        cancel.keyEquivalent = "\r"
    }
}

private struct WeakTab { weak var tab: Tab? }
