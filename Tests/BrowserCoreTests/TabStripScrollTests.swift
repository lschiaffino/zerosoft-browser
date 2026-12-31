import Foundation
import Testing
@testable import BrowserCore

@Suite struct TabStripScrollTests {
    typealias S = TabStripScroll

    @Test func widthsKeepTitlesReadable() {
        #expect(S.minimumWidth >= 76 && S.minimumWidth < S.maximumWidth, "never Safari's sliver, Firefox's floor or more")
        #expect(S.pinnedMinimumWidth < S.pinnedMaximumWidth && S.pinnedMaximumWidth < S.minimumWidth, "a pinned tab stays compact")
    }

    @Test func nothingToScrollWhenEverythingFits() {
        #expect(S.maxOrigin(contentWidth: 800, visibleWidth: 1000) == 0)
        #expect(S.maxOrigin(contentWidth: 1500, visibleWidth: 1000) == 500)
        #expect(S.maxOrigin(contentWidth: .nan, visibleWidth: 1000) == 0)
        #expect(S.clamp(-20, contentWidth: 1500, visibleWidth: 1000) == 0)
        #expect(S.clamp(900, contentWidth: 1500, visibleWidth: 1000) == 500)
        #expect(S.clamp(.infinity, contentWidth: 1500, visibleWidth: 1000) == 0)
    }

    @Test func revealScrollsJustEnough() {
        // In view (with margin): stays.
        #expect(S.originToReveal(tabMinX: 300, tabMaxX: 380, origin: 200, visibleWidth: 1000, contentWidth: 3000) == 200)
        // Past the right edge: its right end plus the margin at the view's right.
        #expect(S.originToReveal(tabMinX: 2000, tabMaxX: 2080, origin: 0, visibleWidth: 1000, contentWidth: 3000) == 2080 + 24 - 1000)
        // Before the left edge: its left end minus the margin.
        #expect(S.originToReveal(tabMinX: 100, tabMaxX: 180, origin: 900, visibleWidth: 1000, contentWidth: 3000) == 76)
        // The first tab: all the way back (never negative).
        #expect(S.originToReveal(tabMinX: 0, tabMaxX: 80, origin: 900, visibleWidth: 1000, contentWidth: 3000) == 0)
        // The last tab: never past the end.
        #expect(S.originToReveal(tabMinX: 2920, tabMaxX: 3000, origin: 0, visibleWidth: 1000, contentWidth: 3000) == 2000)
        // Nothing overflows: always 0.
        #expect(S.originToReveal(tabMinX: 700, tabMaxX: 900, origin: 0, visibleWidth: 1000, contentWidth: 900) == 0)
        // A tab wider than the view: its start shows.
        #expect(S.originToReveal(tabMinX: 500, tabMaxX: 1700, origin: 0, visibleWidth: 1000, contentWidth: 3000) == 500)
        // Partly hidden at the right edge: scrolled in.
        let o = S.originToReveal(tabMinX: 950, tabMaxX: 1030, origin: 0, visibleWidth: 1000, contentWidth: 3000)
        #expect(o + 1000 >= 1030 && o <= 950)
        #expect(S.originToReveal(tabMinX: .nan, tabMaxX: 10, origin: 50, visibleWidth: 1000, contentWidth: 3000) == 50)
    }

    @Test func wheelScrollsTheStripSideways() {
        // A wheel turned down (negative Y in AppKit) scrolls right, a line = 16 pt.
        #expect(S.originAfterScroll(origin: 100, deltaX: 0, deltaY: -3, precise: false, visibleWidth: 1000, contentWidth: 3000) == 148)
        #expect(S.originAfterScroll(origin: 100, deltaX: 0, deltaY: 2, precise: false, visibleWidth: 1000, contentWidth: 3000) == 68)
        // A trackpad swipe left (negative X): right, in points.
        #expect(S.originAfterScroll(origin: 100, deltaX: -40, deltaY: 3, precise: true, visibleWidth: 1000, contentWidth: 3000) == 140)
        // Clamped at both ends.
        #expect(S.originAfterScroll(origin: 10, deltaX: 0, deltaY: 5, precise: false, visibleWidth: 1000, contentWidth: 3000) == 0)
        #expect(S.originAfterScroll(origin: 1990, deltaX: 0, deltaY: -5, precise: false, visibleWidth: 1000, contentWidth: 3000) == 2000)
        // Nothing overflows, or no movement: the event goes on.
        #expect(S.originAfterScroll(origin: 0, deltaX: 0, deltaY: -3, precise: false, visibleWidth: 1000, contentWidth: 900) == nil)
        #expect(S.originAfterScroll(origin: 0, deltaX: 0, deltaY: 0, precise: true, visibleWidth: 1000, contentWidth: 3000) == nil)
        #expect(S.originAfterScroll(origin: 0, deltaX: .nan, deltaY: 1, precise: true, visibleWidth: 1000, contentWidth: 3000) == nil)
    }

    @Test func dragNearAnEndAutoscrolls() {
        // Strip seen from x 80 to 1080 in the window, 3000 pt of tabs.
        #expect(S.autoscrollOrigin(pointerX: 1070, visibleMinX: 80, visibleMaxX: 1080, origin: 0, contentWidth: 3000) == 14)
        #expect(S.autoscrollOrigin(pointerX: 85, visibleMinX: 80, visibleMaxX: 1080, origin: 500, contentWidth: 3000) == 486)
        // In the middle: no scroll.
        #expect(S.autoscrollOrigin(pointerX: 500, visibleMinX: 80, visibleMaxX: 1080, origin: 500, contentWidth: 3000) == nil)
        // Already at the end it heads to: nil (nothing changes).
        #expect(S.autoscrollOrigin(pointerX: 85, visibleMinX: 80, visibleMaxX: 1080, origin: 0, contentWidth: 3000) == nil)
        #expect(S.autoscrollOrigin(pointerX: 1075, visibleMinX: 80, visibleMaxX: 1080, origin: 2000, contentWidth: 3000) == nil)
        // Near the end, the last step stops at the end.
        #expect(S.autoscrollOrigin(pointerX: 1075, visibleMinX: 80, visibleMaxX: 1080, origin: 1995, contentWidth: 3000) == 2000)
        // Everything fits: never.
        #expect(S.autoscrollOrigin(pointerX: 1075, visibleMinX: 80, visibleMaxX: 1080, origin: 0, contentWidth: 900) == nil)
    }

    private func fades(origin: Double, visibleWidth: Double, contentWidth: Double) -> [Double] {
        let f = S.edgeFades(origin: origin, visibleWidth: visibleWidth, contentWidth: contentWidth)
        return [f.leading, f.trailing]
    }
    private func close(_ a: [Double], _ b: [Double]) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy { abs($0 - $1) < 1e-9 }
    }

    @Test func insertionBarStaysInsideTheStrip() {
        // Strip seen from x 80 to 1080.
        #expect(S.markerX(500, visibleMinX: 80, visibleMaxX: 1080) == 500)
        // Just past an end (the bar after the last tab of a strip that
        // hugs its tabs): where it is, as before.
        #expect(S.markerX(1082, visibleMinX: 80, visibleMaxX: 1080) == 1082)
        #expect(S.markerX(78, visibleMinX: 80, visibleMaxX: 1080) == 78)
        // Beside a tab cut at an end: just inside it.
        #expect(S.markerX(1100, visibleMinX: 80, visibleMaxX: 1080) == 1079)
        #expect(S.markerX(40, visibleMinX: 80, visibleMaxX: 1080) == 81)
        // A tab or more out of view: not drawn.
        #expect(S.markerX(1080 + 81, visibleMinX: 80, visibleMaxX: 1080) == nil)
        #expect(S.markerX(-10, visibleMinX: 80, visibleMaxX: 1080) == nil)
        #expect(S.markerX(.nan, visibleMinX: 80, visibleMaxX: 1080) == nil)
        #expect(S.markerX(80, visibleMinX: 80, visibleMaxX: 81) == nil, "no strip to draw in")
    }

    @Test func endsFadeOnlyWhereTabsAreHidden() {
        #expect(S.fadeWidth > 0 && S.fadeWidth <= S.revealMargin, "the tab in front, revealed with its margin, is never faded")
        // At the start: only the right end fades.
        #expect(fades(origin: 0, visibleWidth: 1000, contentWidth: 3000) == [0, 20])
        // In the middle: both.
        #expect(fades(origin: 800, visibleWidth: 1000, contentWidth: 3000) == [20, 20])
        // At the end: only the left.
        #expect(fades(origin: 2000, visibleWidth: 1000, contentWidth: 3000) == [20, 0])
        // A few points off an end: the fade grows in with them.
        #expect(fades(origin: 5, visibleWidth: 1000, contentWidth: 3000) == [5, 20])
        #expect(fades(origin: 1992, visibleWidth: 1000, contentWidth: 3000) == [20, 8])
        // Everything fits, or nonsense: nothing fades.
        #expect(fades(origin: 0, visibleWidth: 1000, contentWidth: 900) == [0, 0])
        #expect(fades(origin: .nan, visibleWidth: 1000, contentWidth: 3000) == [0, 0])
        #expect(fades(origin: 0, visibleWidth: 0, contentWidth: 3000) == [0, 0])
        // Past the end (a stale origin): as if at the end.
        #expect(fades(origin: 5000, visibleWidth: 1000, contentWidth: 3000) == [20, 0])
        // A very narrow view: a third of it at most per end.
        #expect(fades(origin: 100, visibleWidth: 30, contentWidth: 3000) == [10, 10])
    }

    @Test func fadeStopsMakeTheMask() throws {
        #expect(S.fadeStops(origin: 0, visibleWidth: 1000, contentWidth: 900) == nil, "nothing hidden: no mask at all")
        let start = try #require(S.fadeStops(origin: 0, visibleWidth: 1000, contentWidth: 3000))
        #expect(start.map(\.opacity) == [1, 1, 1, 0], "the left end stays solid")
        #expect(close(start.map(\.location), [0, 0, 0.98, 1]))
        let mid = try #require(S.fadeStops(origin: 800, visibleWidth: 1000, contentWidth: 3000))
        #expect(mid.map(\.opacity) == [0, 1, 1, 0])
        #expect(close(mid.map(\.location), [0, 0.02, 0.98, 1]))
        let end = try #require(S.fadeStops(origin: 2000, visibleWidth: 1000, contentWidth: 3000))
        #expect(end.map(\.opacity) == [0, 1, 1, 1], "the right end stays solid")
        // Locations never go backwards.
        for o in stride(from: 0.0, through: 2000, by: 7) {
            guard let s = S.fadeStops(origin: o, visibleWidth: 1000, contentWidth: 3000) else { continue }
            #expect(zip(s, s.dropFirst()).allSatisfy { $0.location <= $1.location })
        }
    }

    /// The vertical column uses the same rules down its length: 30 rows of
    /// 26 pt (+2 spacing, 6 pt padding) in a 500 pt column.
    @Test func theColumnFadesAndRevealsTheSameWay() throws {
        let content = 6 + 30 * 26.0 + 29 * 2 + 6, visible = 500.0
        #expect(fades(origin: 0, visibleWidth: visible, contentWidth: content) == [0, 20], "at the top: only the bottom fades")
        let end = S.maxOrigin(contentWidth: content, visibleWidth: visible)
        #expect(fades(origin: end, visibleWidth: visible, contentWidth: content) == [20, 0], "at the bottom: only the top")
        // Row 20 (from 6 + 20 * 28) brought into view from the top: just far
        // enough that it ends a margin above the bottom, clear of the fade.
        let rowTop = 6 + 20 * 28.0, rowBottom = rowTop + 26
        let o = S.originToReveal(tabMinX: rowTop, tabMaxX: rowBottom, origin: 0, visibleWidth: visible, contentWidth: content)
        #expect(o == rowBottom + S.revealMargin - visible)
        let f = S.edgeFades(origin: o, visibleWidth: visible, contentWidth: content)
        #expect(rowBottom - o <= visible - f.trailing, "the row isn't under the bottom fade")
        #expect(rowTop - o >= f.leading, "nor under the top one")
        // Already in view: the column doesn't move.
        #expect(S.originToReveal(tabMinX: 100, tabMaxX: 126, origin: 0, visibleWidth: visible, contentWidth: content) == 0)
    }
}
