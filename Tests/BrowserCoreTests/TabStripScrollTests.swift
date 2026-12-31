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
}
