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

    @Test func moveToNewWindowOnlyFromNormalWindowsWithAnotherTab() {
        #expect(TabReorder.canMoveToNewWindow(mode: .normal, tabCount: 2, sheetShown: false, closing: false))
        #expect(!TabReorder.canMoveToNewWindow(mode: .private, tabCount: 5, sheetShown: false, closing: false), "private: never")
        #expect(!TabReorder.canMoveToNewWindow(mode: .normal, tabCount: 1, sheetShown: false, closing: false), "the only tab")
        #expect(!TabReorder.canMoveToNewWindow(mode: .normal, tabCount: 3, sheetShown: true, closing: false), "a sheet is up")
        #expect(!TabReorder.canMoveToNewWindow(mode: .normal, tabCount: 3, sheetShown: false, closing: true), "a pop-up being closed")
    }

    @Test func movedReordersAndIgnoresBadIndices() {
        #expect(TabReorder.moved([0, 1, 2, 3], from: 0, to: 2) == [1, 2, 0, 3])
        #expect(TabReorder.moved([0, 1, 2, 3], from: 3, to: 0) == [3, 0, 1, 2])
        #expect(TabReorder.moved([0, 1, 2], from: 1, to: 1) == [0, 1, 2])
        #expect(TabReorder.moved([0, 1, 2], from: 5, to: 0) == [0, 1, 2])
        #expect(TabReorder.moved([0, 1, 2], from: 0, to: 3) == [0, 1, 2])
    }
}
