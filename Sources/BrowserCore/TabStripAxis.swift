import Foundation

/// Which way the tabs run: a strip across the top (as in Safari) or a
/// column down the left side (View ▸ Show Tabs Vertically, as in Chrome,
/// Edge and Firefox). Dragging works the same both ways once a point is
/// read along the tabs and across them: `TabReorder` only ever sees the
/// "along" coordinate (growing in tab order) and the "across" one.
/// Coordinates are window points, y up (AppKit).
public enum TabStripAxis: Equatable, Sendable {
    case horizontal
    case vertical

    /// Where a point lies along the tabs, growing in tab order: x for a
    /// strip, minus y for a column (its first tab is at the top).
    public func along(x: Double, y: Double) -> Double {
        self == .horizontal ? x : -y
    }

    /// Where a point lies across the tabs: y for a strip, x for a column.
    public func across(x: Double, y: Double) -> Double {
        self == .horizontal ? y : x
    }

    /// A rectangle's extent along the tabs, smaller end first.
    public func alongRange(minX: Double, minY: Double, maxX: Double, maxY: Double) -> (minX: Double, maxX: Double) {
        self == .horizontal ? (minX, maxX) : (-maxY, -minY)
    }

    /// A rectangle's extent across the tabs.
    public func acrossRange(minX: Double, minY: Double, maxX: Double, maxY: Double) -> (min: Double, max: Double) {
        self == .horizontal ? (minY, maxY) : (minX, maxX)
    }

    /// Torn off: dragged far enough off the strip (above or below it) or
    /// off the column (left or right of it).
    public func isTearOff(x: Double, y: Double, strip: (minX: Double, minY: Double, maxX: Double, maxY: Double)) -> Bool {
        let r = acrossRange(minX: strip.minX, minY: strip.minY, maxX: strip.maxX, maxY: strip.maxY)
        return TabReorder.isTearOff(pointerY: across(x: x, y: y), stripMinY: r.min, stripMaxY: r.max)
    }

    /// Over another window's tabs (or just beside them), so a dragged tab
    /// would land there.
    public func isOverStrip(x: Double, y: Double, strip: (minX: Double, minY: Double, maxX: Double, maxY: Double)) -> Bool {
        let r = acrossRange(minX: strip.minX, minY: strip.minY, maxX: strip.maxX, maxY: strip.maxY)
        guard TabReorder.isOverStrip(pointerY: across(x: x, y: y), stripMinY: r.min, stripMaxY: r.max) else { return false }
        // A column is only the left edge of a tall window: the pointer must
        // also be beside it, not below its last row's window area.
        if self == .vertical {
            return y >= strip.minY - TabReorder.dropSlop && y <= strip.maxY + TabReorder.dropSlop
        }
        return true
    }

    /// The title a tab button shows: a strip's buttons share the width so
    /// titles are cut short; a column's rows have room for long ones (the
    /// row still truncates what doesn't fit). Pinned tabs keep their one
    /// letter in a strip and show their title in a column.
    /// A collapsed column shows every tab as one letter, pinned or not.
    public func label(title: String, host: String?, pinned: Bool, compact: Bool = false) -> String {
        switch self {
        case .horizontal: return pinned ? TabPinning.label(title: title, host: host) : String(title.prefix(28))
        case .vertical: return compact ? TabPinning.label(title: title, host: host) : String(title.prefix(120))
        }
    }
}

/// The width of the vertical tab column: dragged by its right edge, the
/// same for every window, remembered. Kept where a title still reads and
/// the page keeps most of the window.
public enum TabColumnWidth {
    public static let standard = 220.0
    public static let minimum = 160.0
    public static let maximum = 400.0

    /// A width asked for by a drag (or read back from the defaults, which
    /// anyone can edit): inside the range; anything not a number is the
    /// standard width.
    public static func clamped(_ w: Double) -> Double {
        guard w.isFinite else { return standard }
        return min(max(w, minimum), maximum)
    }

    /// While the edge is dragged: the width it started at, moved by how far
    /// the pointer went (right is wider).
    public static func dragged(from start: Double, dx: Double) -> Double { clamped(start + dx) }

    /// Collapsed (View ▸ Collapse Tab Column, ⌃⌘S): one letter per tab.
    public static let collapsed = 52.0
    /// Dragged narrower than this, the column snaps shut (as Finder's
    /// sidebar does); wider, it opens at least at `minimum`.
    public static let collapseBelow = 110.0

    /// Where an edge drag leaves the column: from its starting width
    /// (`collapsed` if it started shut), moved by `dx`. Below
    /// `collapseBelow` it is collapsed (and keeps `start` as the width to
    /// open at later); otherwise open at the clamped width.
    public static func dragged(from start: Double, startCollapsed: Bool, dx: Double) -> (width: Double, collapsed: Bool) {
        let raw = (startCollapsed ? collapsed : start) + dx
        guard raw.isFinite else { return (clamped(start), startCollapsed) }
        if raw < collapseBelow { return (clamped(start), true) }
        return (clamped(raw), false)
    }

    /// The column's width on screen.
    public static func shown(width: Double, collapsed isCollapsed: Bool) -> Double {
        isCollapsed ? collapsed : clamped(width)
    }
}
