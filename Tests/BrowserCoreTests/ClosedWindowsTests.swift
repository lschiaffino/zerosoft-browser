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
