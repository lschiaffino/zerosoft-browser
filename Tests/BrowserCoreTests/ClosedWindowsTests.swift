import CoreGraphics
import Foundation
import Testing
@testable import BrowserCore

@Suite struct ClosedWindowsTests {
    let t0 = Date(timeIntervalSince1970: 1_000)
    let t1 = Date(timeIntervalSince1970: 2_000)

    @Test func reopensWhicheverClosedLast() {
        #expect(ClosedWindows.next(lastTab: nil, lastWindow: nil) == nil)
        #expect(ClosedWindows.next(lastTab: t0, lastWindow: nil) == .tab)
        #expect(ClosedWindows.next(lastTab: nil, lastWindow: t0) == .window)
        #expect(ClosedWindows.next(lastTab: t0, lastWindow: t1) == .window, "the window closed after the tab")
        #expect(ClosedWindows.next(lastTab: t1, lastWindow: t0) == .tab, "the tab closed after the window")
        #expect(ClosedWindows.next(lastTab: t0, lastWindow: t0) == .tab, "a tie keeps this window's tab")
    }

    @Test func privateWindowsOnlyGetTheirOwnTabsBack() {
        #expect(ClosedWindows.next(lastTab: nil, lastWindow: t1, windowAllowed: false) == nil)
        #expect(ClosedWindows.next(lastTab: t0, lastWindow: t1, windowAllowed: false) == .tab)
    }

    @Test func contentOfAClosingWindow() {
        let open = ClosedWindows.content(open: ["a", "b"], closed: ["x"], closedLastTab: false)
        #expect(open?.tabs == ["a", "b"] && open?.closed == ["x"])
        // ⌘W on the last tab: that tab (the newest closed one) is the window.
        let last = ClosedWindows.content(open: [String](), closed: ["x", "y"], closedLastTab: true)
        #expect(last?.tabs == ["y"] && last?.closed == ["x"])
        // Merged away, last tab moved out or closed by the page: nothing.
        #expect(ClosedWindows.content(open: [String](), closed: ["x", "y"], closedLastTab: false) == nil)
        #expect(ClosedWindows.content(open: [String](), closed: [String](), closedLastTab: true) == nil)
    }

    @Test func closeGroupOnAWindowOfOnlyThatGroupKeepsTheWholeGroup() {
        let all = ClosedWindows.content(open: [String](), closed: ["x", "g2", "g3", "g1"], closedLastTab: true, lastCount: 3)
        #expect(all?.tabs == ["g2", "g3", "g1"] && all?.closed == ["x"])
        let over = ClosedWindows.content(open: [String](), closed: ["g1", "g2"], closedLastTab: true, lastCount: 9)
        #expect(over?.tabs == ["g1", "g2"] && over?.closed == [], "clamped to what is there")
        let open = ClosedWindows.content(open: ["a"], closed: ["x"], closedLastTab: false, lastCount: 3)
        #expect(open?.tabs == ["a"], "open tabs: the count doesn't matter")
    }

    @Test func closedTabsReassembleInStripOrder() {
        // [g1 g2 g3], g1 in front: Close Group closes g2 (at 1), g3 (at 1), g1 (at 0).
        let r = ClosedWindows.reassembled(indices: [1, 1, 0])
        #expect(r.order == [2, 0, 1] && r.front == 0, "g1 g2 g3, g1 in front")
        // [a b c], b in front: a (0), c (1), b (0).
        let s = ClosedWindows.reassembled(indices: [0, 1, 0])
        #expect(s.order == [0, 2, 1] && s.front == 1, "a b c, b in front (\(s.order))")
        #expect(ClosedWindows.reassembled(indices: [7]).order == [0], "an index past the end is clamped")
        #expect(ClosedWindows.reassembled(indices: []).order == [])
    }

    @Test func selectedIsClamped() {
        #expect(ClosedWindows.selected(2, count: 3) == 2)
        #expect(ClosedWindows.selected(5, count: 3) == 2)
        #expect(ClosedWindows.selected(-1, count: 3) == 0)
        #expect(ClosedWindows.selected(0, count: 0) == 0)
    }

    @Test func frameStaysOnlyIfStillOnAScreen() {
        let main = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let side = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
        let w = CGRect(x: 100, y: 50, width: 1280, height: 820)
        #expect(ClosedWindows.frame(w, screens: [main]) == w)
        let onSide = CGRect(x: 1600, y: 100, width: 1000, height: 700)
        #expect(ClosedWindows.frame(onSide, screens: [main, side]) == onSide)
        #expect(ClosedWindows.frame(onSide, screens: [main]) == nil, "its screen is gone")
        let sliver = CGRect(x: 1400, y: 100, width: 1000, height: 700)
        #expect(ClosedWindows.frame(sliver, screens: [main]) == nil, "only 40 pt of it would show")
        #expect(ClosedWindows.frame(.zero, screens: [main]) == nil)
        #expect(ClosedWindows.frame(CGRect(x: CGFloat.infinity, y: 0, width: 10, height: 10), screens: [main]) == nil)
        #expect(ClosedWindows.frame(w, screens: []) == nil)
    }

    @Test func stackKeepsTheNewestWindows() {
        var stack = ClosedTabStack<Int>(limit: ClosedWindows.limit)
        for i in 0..<15 { stack.push(i) }
        #expect(stack.entries == Array(5..<15))
        #expect(stack.pop() == 14)
    }
}
