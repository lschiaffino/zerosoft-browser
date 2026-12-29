import Foundation
import Testing
@testable import BrowserCore

@Suite struct TabReorderTests {
    let p: [Bool] = [true, true, false, false, false]  // two pinned, three not

    @Test func pinnedTabsMoveOnlyInsideTheBlock() {
        #expect(TabReorder.allowedRange(of: 0, pinned: p) == 0...1)
        #expect(TabReorder.allowedRange(of: 1, pinned: p) == 0...1)
        #expect(TabReorder.allowedRange(of: 2, pinned: p) == 2...4)
        #expect(TabReorder.allowedRange(of: 4, pinned: p) == 2...4)
        #expect(TabReorder.allowedRange(of: 5, pinned: p) == nil)
        #expect(TabReorder.allowedRange(of: -1, pinned: p) == nil)
        #expect(TabReorder.allowedRange(of: 0, pinned: [false]) == 0...0)
        #expect(TabReorder.allowedRange(of: 0, pinned: [true]) == 0...0)
        // A stray pinned flag after the block counts as unpinned.
        #expect(TabReorder.allowedRange(of: 2, pinned: [false, false, true]) == 0...2)
    }

    @Test func destinationIsClamped() {
        #expect(TabReorder.destination(of: 4, proposed: 0, pinned: p) == 2, "an unpinned tab never goes into the block")
        #expect(TabReorder.destination(of: 0, proposed: 4, pinned: p) == 1, "a pinned tab never leaves the block")
        #expect(TabReorder.destination(of: 3, proposed: 99, pinned: p) == 4)
        #expect(TabReorder.destination(of: 3, proposed: 3, pinned: p) == 3)
        #expect(TabReorder.destination(of: 9, proposed: 0, pinned: p) == nil)
    }

    @Test func stepStopsAtTheEdgesWithoutWrapping() {
        #expect(TabReorder.step(2, by: -1, pinned: p) == nil, "the first unpinned tab can't go into the block")
        #expect(TabReorder.step(2, by: 1, pinned: p) == 3)
        #expect(TabReorder.step(4, by: 1, pinned: p) == nil)
        #expect(TabReorder.step(1, by: -1, pinned: p) == 0)
        #expect(TabReorder.step(1, by: 1, pinned: p) == nil, "the last pinned tab can't leave the block")
        #expect(TabReorder.step(0, by: -1, pinned: [false]) == nil)
    }

    /// Five tabs 100 pt wide, 4 pt apart.
    var frames: [(minX: Double, maxX: Double)] { (0..<5).map { (Double($0) * 104, Double($0) * 104 + 100) } }

    @Test func dropIndexFollowsNeighbourMiddles() {
        let none = [Bool](repeating: false, count: 5)
        // Tab 0 dragged right: past tab 1's middle (154) → 1, past tab 2's (258) → 2.
        #expect(TabReorder.dropIndex(dragging: 0, pointerX: 150, frames: frames, pinned: none) == 0)
        #expect(TabReorder.dropIndex(dragging: 0, pointerX: 160, frames: frames, pinned: none) == 1)
        #expect(TabReorder.dropIndex(dragging: 0, pointerX: 260, frames: frames, pinned: none) == 2)
        #expect(TabReorder.dropIndex(dragging: 0, pointerX: 9999, frames: frames, pinned: none) == 4)
        // Tab 4 dragged left.
        #expect(TabReorder.dropIndex(dragging: 4, pointerX: 370, frames: frames, pinned: none) == 4)
        #expect(TabReorder.dropIndex(dragging: 4, pointerX: 360, frames: frames, pinned: none) == 3)
        #expect(TabReorder.dropIndex(dragging: 4, pointerX: -50, frames: frames, pinned: none) == 0)
        // Standing still over itself: no move.
        #expect(TabReorder.dropIndex(dragging: 2, pointerX: 258, frames: frames, pinned: none) == 2)
    }

    @Test func dropIndexKeepsThePinnedBlock() {
        #expect(TabReorder.dropIndex(dragging: 3, pointerX: 0, frames: frames, pinned: p) == 2)
        #expect(TabReorder.dropIndex(dragging: 0, pointerX: 9999, frames: frames, pinned: p) == 1)
        #expect(TabReorder.dropIndex(dragging: 0, pointerX: 160, frames: frames, pinned: p) == 1)
    }

    @Test func dropIndexRejectsMismatchedInput() {
        #expect(TabReorder.dropIndex(dragging: 0, pointerX: 0, frames: Array(frames.prefix(3)), pinned: p) == nil)
        #expect(TabReorder.dropIndex(dragging: 7, pointerX: 0, frames: frames, pinned: p) == nil)
    }

    @Test func smallMovesAreStillClicks() {
        #expect(!TabReorder.isDrag(dx: 2, dy: 2))
        #expect(!TabReorder.isDrag(dx: 0, dy: 3.9))
        #expect(TabReorder.isDrag(dx: 4, dy: 0))
        #expect(TabReorder.isDrag(dx: -3, dy: -3))
    }

    @Test func tearOffOnlyWellAwayFromTheStrip() {
        // Strip from y 790 to 812 (window coordinates, y up).
        #expect(!TabReorder.isTearOff(pointerY: 800, stripMinY: 790, stripMaxY: 812))
        #expect(!TabReorder.isTearOff(pointerY: 760, stripMinY: 790, stripMaxY: 812), "a sloppy drag just below the strip still reorders")
        #expect(!TabReorder.isTearOff(pointerY: 750, stripMinY: 790, stripMaxY: 812))
        #expect(TabReorder.isTearOff(pointerY: 749, stripMinY: 790, stripMaxY: 812))
        #expect(TabReorder.isTearOff(pointerY: 300, stripMinY: 790, stripMaxY: 812))
        #expect(!TabReorder.isTearOff(pointerY: 852, stripMinY: 790, stripMaxY: 812))
        #expect(TabReorder.isTearOff(pointerY: 853, stripMinY: 790, stripMaxY: 812), "above the window too")
    }

    let screen = (minX: 0.0, minY: 0.0, maxX: 1440.0, maxY: 875.0)  // visible area under a 25 pt menu bar

    func torn(_ x: Double, _ y: Double, w: Double = 1280, h: Double = 820) -> (x: Double, y: Double, width: Double, height: Double) {
        TabReorder.tornOffFrame(pointerX: x, pointerY: y, size: (w, h), minSize: (640, 420), stripFromTop: 16,
                                stripFromLeft: 120, visible: screen)
    }

    @Test func tornOffWindowPutsItsStripUnderThePointer() {
        let f = torn(130, 850)
        #expect(f.x == 10 && f.y + f.height == 866 && f.width == 1280 && f.height == 820)
    }

    @Test func tornOffWindowStaysOnScreen() {
        // Near the top: never under the menu bar.
        #expect(torn(400, 870).y + torn(400, 870).height == 875)
        // Low: shrunk to keep the bottom on screen, top still at the pointer.
        let low = torn(400, 500)
        #expect(low.y == 0 && low.y + low.height == 516 && low.height == 516)
        // Very low: not below the minimum height, moved up instead.
        let floor = torn(400, 100)
        #expect(floor.height == 420 && floor.y == 0)
        // Right edge and left edge.
        #expect(torn(1430, 850).x == 1440 - 1280)
        #expect(torn(5, 850).x == 0)
        // A small second screen: the window is shrunk to fit it.
        let small = TabReorder.tornOffFrame(pointerX: 100, pointerY: 500, size: (1280, 820), minSize: (640, 420), stripFromTop: 16,
                                            stripFromLeft: 120, visible: (0, 0, 800, 600))
        #expect(small.width == 800 && small.x == 0 && small.y >= 0 && small.y + small.height <= 600)
    }

    @Test func moveToNewWindowOnlyFromNormalWindowsWithAnotherTab() {
        #expect(TabReorder.canMoveToNewWindow(mode: .normal, tabCount: 2, sheetShown: false, closing: false))
        #expect(!TabReorder.canMoveToNewWindow(mode: .private, tabCount: 5, sheetShown: false, closing: false), "private: never")
        #expect(!TabReorder.canMoveToNewWindow(mode: .normal, tabCount: 1, sheetShown: false, closing: false), "the only tab")
        #expect(!TabReorder.canMoveToNewWindow(mode: .normal, tabCount: 3, sheetShown: true, closing: false), "a sheet is up")
        #expect(!TabReorder.canMoveToNewWindow(mode: .normal, tabCount: 3, sheetShown: false, closing: true), "a pop-up being closed")
    }

    @Test func moveToAnotherWindowOnlyBetweenNormalWindows() {
        #expect(TabReorder.canMoveToWindow(from: .normal, to: .normal, sameWindow: false, sheetShown: false,
                                           targetSheetShown: false, closing: false))
        #expect(!TabReorder.canMoveToWindow(from: .private, to: .normal, sameWindow: false, sheetShown: false,
                                            targetSheetShown: false, closing: false), "out of a private window")
        #expect(!TabReorder.canMoveToWindow(from: .normal, to: .private, sameWindow: false, sheetShown: false,
                                            targetSheetShown: false, closing: false), "into a private window")
        #expect(!TabReorder.canMoveToWindow(from: .private, to: .private, sameWindow: false, sheetShown: false,
                                            targetSheetShown: false, closing: false), "between private windows (separate stores)")
        #expect(!TabReorder.canMoveToWindow(from: .normal, to: .normal, sameWindow: true, sheetShown: false,
                                            targetSheetShown: false, closing: false), "the same window")
        #expect(!TabReorder.canMoveToWindow(from: .normal, to: .normal, sameWindow: false, sheetShown: true,
                                            targetSheetShown: false, closing: false), "a sheet in the source")
        #expect(!TabReorder.canMoveToWindow(from: .normal, to: .normal, sameWindow: false, sheetShown: false,
                                            targetSheetShown: true, closing: false), "a sheet in the target")
        #expect(!TabReorder.canMoveToWindow(from: .normal, to: .normal, sameWindow: false, sheetShown: false,
                                            targetSheetShown: false, closing: true), "a pop-up being closed")
    }

    @Test func dropsOnlyOnOrNearTheStrip() {
        #expect(TabReorder.isOverStrip(pointerY: 800, stripMinY: 790, stripMaxY: 810))
        #expect(TabReorder.isOverStrip(pointerY: 790 - TabReorder.dropSlop, stripMinY: 790, stripMaxY: 810))
        #expect(TabReorder.isOverStrip(pointerY: 810 + TabReorder.dropSlop, stripMinY: 790, stripMaxY: 810))
        #expect(!TabReorder.isOverStrip(pointerY: 790 - TabReorder.dropSlop - 1, stripMinY: 790, stripMaxY: 810), "over the page")
        #expect(!TabReorder.isOverStrip(pointerY: 811 + TabReorder.dropSlop, stripMinY: 790, stripMaxY: 810), "above the strip")
    }

    @Test func insertionKeepsThePinnedBlock() {
        // p: two pinned, three not.
        #expect(TabReorder.insertionIndex(proposed: 0, pinned: p, isPinned: false) == 2, "never into the pinned block")
        #expect(TabReorder.insertionIndex(proposed: 3, pinned: p, isPinned: false) == 3)
        #expect(TabReorder.insertionIndex(proposed: 9, pinned: p, isPinned: false) == 5, "at most the end")
        #expect(TabReorder.insertionIndex(proposed: 4, pinned: p, isPinned: true) == 2, "a pinned tab ends the block at most")
        #expect(TabReorder.insertionIndex(proposed: -3, pinned: p, isPinned: true) == 0)
        #expect(TabReorder.insertionIndex(proposed: 0, pinned: [], isPinned: false) == 0, "an empty strip")
        #expect(TabReorder.insertionIndex(proposed: 0, pinned: [], isPinned: true) == 0)
    }

    @Test func insertionFollowsThePointer() {
        let frames: [(minX: Double, maxX: Double)] = [(0, 40), (44, 84), (88, 188), (192, 292), (296, 396)]
        #expect(TabReorder.insertionIndex(pointerX: 137, frames: frames, pinned: p, isPinned: false) == 2, "left half of the first unpinned tab")
        #expect(TabReorder.insertionIndex(pointerX: 139, frames: frames, pinned: p, isPinned: false) == 3, "past its middle")
        #expect(TabReorder.insertionIndex(pointerX: 999, frames: frames, pinned: p, isPinned: false) == 5)
        #expect(TabReorder.insertionIndex(pointerX: 10, frames: frames, pinned: p, isPinned: false) == 2, "over a pinned tab: after the block")
        #expect(TabReorder.insertionIndex(pointerX: 30, frames: frames, pinned: p, isPinned: true) == 1)
        #expect(TabReorder.insertionIndex(pointerX: 999, frames: frames, pinned: p, isPinned: true) == 2)
        #expect(TabReorder.insertionIndex(pointerX: 10, frames: Array(frames.prefix(2)), pinned: p, isPinned: false) == 5,
                "frames that don't match: the end")
    }

    @Test func windowsAreListedByFrontTabAndCount() {
        #expect(TabReorder.windowMenuTitle(frontTitle: "Inbox", tabCount: 1) == "Inbox")
        #expect(TabReorder.windowMenuTitle(frontTitle: "Inbox", tabCount: 2) == "Inbox and 1 other tab")
        #expect(TabReorder.windowMenuTitle(frontTitle: "Inbox", tabCount: 7) == "Inbox and 6 other tabs")
        #expect(TabReorder.windowMenuTitle(frontTitle: "  \n", tabCount: 1) == "Untitled")
        #expect(TabReorder.windowMenuTitle(frontTitle: " Two\n\nlines\tand\u{0007}more ", tabCount: 1) == "Two lines and more",
                "one line in the menu")
        let long = TabReorder.windowMenuTitle(frontTitle: String(repeating: "a", count: 100), tabCount: 3, limit: 10)
        #expect(long == String(repeating: "a", count: 9) + "… and 2 other tabs")
        #expect(TabReorder.windowMenuTitle(frontTitle: "exactly10!", tabCount: 1, limit: 10) == "exactly10!", "at the limit: kept whole")
    }

    @Test func movedReordersAndIgnoresBadIndices() {
        #expect(TabReorder.moved([0, 1, 2, 3], from: 0, to: 2) == [1, 2, 0, 3])
        #expect(TabReorder.moved([0, 1, 2, 3], from: 3, to: 0) == [3, 0, 1, 2])
        #expect(TabReorder.moved([0, 1, 2], from: 1, to: 1) == [0, 1, 2])
        #expect(TabReorder.moved([0, 1, 2], from: 5, to: 0) == [0, 1, 2])
        #expect(TabReorder.moved([0, 1, 2], from: 0, to: 3) == [0, 1, 2])
    }
}
