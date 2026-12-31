import Foundation

/// The tab strip across the top when it holds more tabs than fit.
///
/// Safari and Chrome shrink every tab until it is a sliver with no title
/// left to read. Firefox stops at a minimum width and lets the strip
/// scroll; so do we: a strip tab never gets narrower than `minimumWidth`,
/// the strip scrolls sideways past that, the tab in front is always
/// scrolled into view, and a plain mouse wheel (up/down) scrolls it, as in
/// Firefox. Coordinates here are along the strip, in points, from its
/// left edge (the scrolled content's own coordinates).
public enum TabStripScroll {
    /// A strip tab with a title stops shrinking here (Firefox: 76 px):
    /// about eight characters still read.
    public static let minimumWidth = 80.0
    /// And never grows past this (as before: a lone tab isn't a bar).
    public static let maximumWidth = 220.0
    /// A pinned tab's single letter.
    public static let pinnedMinimumWidth = 36.0
    /// And no wider (room for a camera or audio mark beside it), even
    /// when the strip has room to spare.
    public static let pinnedMaximumWidth = 52.0
    /// Room left beside a tab scrolled into view, so the next one shows
    /// it is there to scroll to.
    public static let revealMargin = 24.0

    /// How far each end of a scrolled strip fades out, at most. Below
    /// `revealMargin`, so the tab in front (revealed with that margin)
    /// is never faded (except in a strip so narrow, under ~130 pt, that
    /// the margin itself shrinks).
    public static let fadeWidth = 20.0

    /// How far each end of the strip fades: as much as is hidden past
    /// that end, up to `fadeWidth` (so the fade grows in as the strip
    /// scrolls off an end, and is gone right at the end). Both 0 when
    /// everything fits. Neither takes more than a third of the view.
    public static func edgeFades(origin: Double, visibleWidth: Double, contentWidth: Double) -> (leading: Double, trailing: Double) {
        guard origin.isFinite, visibleWidth.isFinite, contentWidth.isFinite, visibleWidth > 0 else { return (0, 0) }
        let o = clamp(origin, contentWidth: contentWidth, visibleWidth: visibleWidth)
        let cap = min(fadeWidth, visibleWidth / 3)
        let hiddenAfter = maxOrigin(contentWidth: contentWidth, visibleWidth: visibleWidth) - o
        return (min(cap, max(0, o)), min(cap, max(0, hiddenAfter)))
    }

    /// The fade as gradient stops across the view (location 0…1, opacity
    /// 0 or 1), left to right; nil when nothing is hidden (no mask).
    public static func fadeStops(origin: Double, visibleWidth: Double, contentWidth: Double) -> [(location: Double, opacity: Double)]? {
        let (l, t) = edgeFades(origin: origin, visibleWidth: visibleWidth, contentWidth: contentWidth)
        guard l > 0 || t > 0 else { return nil }
        return [(0, l > 0 ? 0 : 1), (l / visibleWidth, 1), (1 - t / visibleWidth, 1), (1, t > 0 ? 0 : 1)]
    }

    /// The farthest the strip can scroll (0 when everything fits).
    public static func maxOrigin(contentWidth: Double, visibleWidth: Double) -> Double {
        guard contentWidth.isFinite, visibleWidth.isFinite else { return 0 }
        return max(0, contentWidth - visibleWidth)
    }

    /// Keeps `origin` inside the scrollable range.
    public static func clamp(_ origin: Double, contentWidth: Double, visibleWidth: Double) -> Double {
        guard origin.isFinite else { return 0 }
        return min(max(0, origin), maxOrigin(contentWidth: contentWidth, visibleWidth: visibleWidth))
    }

    /// Where the strip scrolls so the tab from `tabMinX` to `tabMaxX` is in
    /// view: unchanged if it already is (with `revealMargin` on each side,
    /// when there is room for it), else just far enough. A tab wider than
    /// the view shows its start.
    public static func originToReveal(tabMinX: Double, tabMaxX: Double, origin: Double,
                                      visibleWidth: Double, contentWidth: Double) -> Double {
        guard tabMinX.isFinite, tabMaxX.isFinite, visibleWidth > 0 else { return clamp(origin, contentWidth: contentWidth, visibleWidth: visibleWidth) }
        let margin = max(0, min(revealMargin, (visibleWidth - (tabMaxX - tabMinX)) / 2))
        var o = origin
        if tabMaxX + margin > o + visibleWidth { o = tabMaxX + margin - visibleWidth }
        if tabMinX - margin < o { o = tabMinX - margin }
        return clamp(o, contentWidth: contentWidth, visibleWidth: visibleWidth)
    }

    /// A scroll-wheel event over the strip: where it scrolls to, or nil to
    /// let the event go on (nothing to scroll, or nothing horizontal or
    /// vertical in it). A sideways swipe scrolls as it is; a wheel turned
    /// up or down (no sideways part) scrolls the strip too, in the system's
    /// scroll direction (natural scrolling flips the deltas AppKit hands
    /// over). `precise`: a trackpad or Magic Mouse (points), else a wheel
    /// (lines, `lineStep` points each).
    public static func originAfterScroll(origin: Double, deltaX: Double, deltaY: Double, precise: Bool,
                                         visibleWidth: Double, contentWidth: Double, lineStep: Double = 16) -> Double? {
        guard maxOrigin(contentWidth: contentWidth, visibleWidth: visibleWidth) > 0,
              deltaX.isFinite, deltaY.isFinite else { return nil }
        // AppKit's deltas: positive X is content moving right (scroll left),
        // positive Y is content moving down (scroll up, toward the start).
        let d = abs(deltaX) >= abs(deltaY) ? deltaX : deltaY
        guard d != 0 else { return nil }
        let step = precise ? d : d * lineStep
        return clamp(origin - step, contentWidth: contentWidth, visibleWidth: visibleWidth)
    }

    /// Where the insertion bar is drawn along a scrolled strip, in window
    /// points: at `x` when it is in view or within `slack` of an end (the
    /// bar just past the last tab, outside a strip that hugs its tabs);
    /// just inside the nearer end when the place is hidden by less than a
    /// tab (`minimumWidth`: beside a tab cut at the edge, where the
    /// pointer still is); nil when it is farther out (nothing drawn).
    public static func markerX(_ x: Double, visibleMinX: Double, visibleMaxX: Double,
                               slack: Double = 3, inset: Double = 1) -> Double? {
        guard x.isFinite, visibleMaxX - visibleMinX > 2 * inset else { return nil }
        if x >= visibleMinX - slack && x <= visibleMaxX + slack { return x }
        if x < visibleMinX { return x > visibleMinX - minimumWidth ? visibleMinX + inset : nil }
        return x < visibleMaxX + minimumWidth ? visibleMaxX - inset : nil
    }

    /// While a tab is dragged near either end of a scrolled strip: the
    /// next origin (a step toward that end), or nil when the pointer
    /// isn't near an end or the strip can't go further. `pointerX`,
    /// `visibleMinX`, `visibleMaxX`: window points along the strip.
    public static func autoscrollOrigin(pointerX: Double, visibleMinX: Double, visibleMaxX: Double, origin: Double,
                                        contentWidth: Double, edge: Double = 24, step: Double = 14) -> Double? {
        let visibleWidth = visibleMaxX - visibleMinX
        guard visibleWidth > 0, pointerX.isFinite else { return nil }
        var o = origin
        if pointerX < visibleMinX + edge { o -= step }
        else if pointerX > visibleMaxX - edge { o += step }
        else { return nil }
        let c = clamp(o, contentWidth: contentWidth, visibleWidth: visibleWidth)
        return c == clamp(origin, contentWidth: contentWidth, visibleWidth: visibleWidth) ? nil : c
    }
}
