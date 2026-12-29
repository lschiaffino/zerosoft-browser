import Foundation

/// Reordering tabs: dragging a tab along the strip, or Window ▸ Move Tab
/// Left / Right (⌃⇧PageUp / ⌃⇧PageDown, as in Chrome and Firefox). The
/// pinned block stays whole: a pinned tab moves only among pinned tabs and
/// any other tab only after them (to pin or unpin, use the tab menu).
public enum TabReorder {
    /// The range of places the tab at `index` may take.
    public static func allowedRange(of index: Int, pinned: [Bool]) -> ClosedRange<Int>? {
        guard pinned.indices.contains(index) else { return nil }
        let block = TabPinning.pinnedCount(pinned)
        // A pinned flag after the block can't happen (insertion keeps the
        // block whole); treat that tab as unpinned so it never jumps.
        return index < block ? 0...(block - 1) : block...(pinned.count - 1)
    }

    /// Where the tab at `index` ends up when asked to go to `proposed`
    /// (an index in the final order), kept inside its allowed range.
    public static func destination(of index: Int, proposed: Int, pinned: [Bool]) -> Int? {
        guard let range = allowedRange(of: index, pinned: pinned) else { return nil }
        return min(max(proposed, range.lowerBound), range.upperBound)
    }

    /// Move Tab Left (-1) / Right (+1): the new place, or nil at the edge
    /// of its range (no wrapping, as in Chrome).
    public static func step(_ index: Int, by offset: Int, pinned: [Bool]) -> Int? {
        guard let range = allowedRange(of: index, pinned: pinned) else { return nil }
        let to = index + offset
        return range.contains(to) ? to : nil
    }

    /// While dragging: the place for the dragged tab when the pointer is at
    /// `x`, given every tab's left and right edges in strip order (the
    /// dragged one included). The dragged tab goes past a neighbour once
    /// the pointer crosses that neighbour's middle; the result is clamped
    /// to the tab's allowed range.
    public static func dropIndex(dragging index: Int, pointerX x: Double, frames: [(minX: Double, maxX: Double)],
                                 pinned: [Bool]) -> Int? {
        guard frames.count == pinned.count, frames.indices.contains(index) else { return nil }
        let before = frames.indices.filter { $0 != index && (frames[$0].minX + frames[$0].maxX) / 2 < x }.count
        return destination(of: index, proposed: before, pinned: pinned)
    }

    /// A press turns into a drag once the pointer moved this far (points),
    /// so a slightly shaky click still selects the tab.
    public static let dragThreshold = 4.0

    public static func isDrag(dx: Double, dy: Double) -> Bool {
        dx * dx + dy * dy >= dragThreshold * dragThreshold
    }

    /// Dragged this far (points) above or below the tab strip, a tab is
    /// torn off: let go there and it moves to a new window of its own.
    public static let tearOffDistance = 40.0

    public static func isTearOff(pointerY y: Double, stripMinY: Double, stripMaxY: Double) -> Bool {
        y < stripMinY - tearOffDistance || y > stripMaxY + tearOffDistance
    }

    /// A torn-off tab's new window: its tab strip under the pointer
    /// (`stripFromTop` / `stripFromLeft`: where the strip's first tab sits
    /// in the window, from its top-left corner), then kept on the screen's
    /// visible area: never under the menu bar or off an edge, shrunk to fit
    /// (not below `minSize`). Rectangles in screen points, y up.
    public static func tornOffFrame(pointerX: Double, pointerY: Double, size: (width: Double, height: Double),
                                    minSize: (width: Double, height: Double), stripFromTop: Double, stripFromLeft: Double,
                                    visible: (minX: Double, minY: Double, maxX: Double, maxY: Double))
        -> (x: Double, y: Double, width: Double, height: Double) {
        let width = max(min(size.width, visible.maxX - visible.minX), min(minSize.width, visible.maxX - visible.minX))
        var top = min(pointerY + stripFromTop, visible.maxY)
        var height = size.height
        // Shrink to keep the bottom on screen, then move up if still needed.
        if top - height < visible.minY { height = max(top - visible.minY, minSize.height) }
        height = min(height, visible.maxY - visible.minY)
        if top - height < visible.minY { top = visible.minY + height }
        let x = min(max(pointerX - stripFromLeft, visible.minX), visible.maxX - width)
        return (x, top - height, width, height)
    }

    /// Move Tab to New Window: normal windows only (a private window's tabs
    /// share its own in-memory store, which no other window has), never a
    /// window's only tab, not while a sheet is up (it belongs to a tab), and
    /// not a pop-up its page is closing.
    public static func canMoveToNewWindow(mode: BrowsingMode, tabCount: Int, sheetShown: Bool, closing: Bool) -> Bool {
        mode.keepsWebsiteData && tabCount > 1 && !sheetShown && !closing
    }

    /// Moving a tab into another window that is already open (dragged onto
    /// its strip, or from the tab menu): both normal windows (a private
    /// window's tabs live in its own in-memory store), not the same window,
    /// no sheet up in either (it belongs to a tab there), not a pop-up its
    /// page is closing. A window's only tab may go: that window then closes.
    public static func canMoveToWindow(from: BrowsingMode, to: BrowsingMode, sameWindow: Bool, sheetShown: Bool,
                                       targetSheetShown: Bool, closing: Bool) -> Bool {
        from.keepsWebsiteData && to.keepsWebsiteData && !sameWindow && !sheetShown && !targetSheetShown && !closing
    }

    /// How far (points) above or below another window's tab strip the
    /// pointer still drops a tab into that strip.
    public static let dropSlop = 12.0

    public static func isOverStrip(pointerY y: Double, stripMinY: Double, stripMaxY: Double) -> Bool {
        y >= stripMinY - dropSlop && y <= stripMaxY + dropSlop
    }

    /// A tab arriving in a window's strip at `proposed` (an index among the
    /// tabs already there, `pinned` their flags): kept to its range, so a
    /// pinned tab joins the pinned block and any other tab comes after it.
    public static func insertionIndex(proposed: Int, pinned: [Bool], isPinned: Bool) -> Int {
        let block = TabPinning.pinnedCount(pinned)
        return isPinned ? min(max(proposed, 0), block) : min(max(proposed, block), pinned.count)
    }

    /// Dropped onto another window's strip at `x`: past every tab there
    /// whose middle is left of the pointer, then kept to its range. Frames
    /// that don't match the tabs (a strip not drawn yet) mean the end.
    public static func insertionIndex(pointerX x: Double, frames: [(minX: Double, maxX: Double)], pinned: [Bool],
                                      isPinned: Bool) -> Int {
        let before = frames.count == pinned.count ? frames.filter { ($0.minX + $0.maxX) / 2 < x }.count : pinned.count
        return insertionIndex(proposed: before, pinned: pinned, isPinned: isPinned)
    }

    /// A window as listed in the tab menu's Move Tab to Window: its front
    /// tab's title (cut to `limit` characters), and how many more tabs it
    /// has, as in Chrome ("Inbox and 3 other tabs").
    public static func windowMenuTitle(frontTitle: String, tabCount: Int, limit: Int = 40) -> String {
        // One line: runs of spaces, line breaks and control characters become one space.
        let breaks = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
        let trimmed = frontTitle.unicodeScalars.split { breaks.contains($0) }.map { String(String.UnicodeScalarView($0)) }
            .joined(separator: " ")
        let base = trimmed.isEmpty ? "Untitled" : trimmed
        let title = base.count > limit ? String(base.prefix(max(1, limit - 1))) + "…" : base
        switch tabCount {
        case ...1: return title
        case 2: return "\(title) and 1 other tab"
        default: return "\(title) and \(tabCount - 1) other tabs"
        }
    }

    /// `order` with the element at `from` moved to `to` (indices in the final order).
    public static func moved<T>(_ order: [T], from: Int, to: Int) -> [T] {
        guard order.indices.contains(from), order.indices.contains(to) else { return order }
        var r = order
        let x = r.remove(at: from)
        r.insert(x, at: to)
        return r
    }
}
