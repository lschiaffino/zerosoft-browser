import Foundation
import Testing
@testable import BrowserCore

@Suite struct TabStripAxisTests {
    // A column of three rows, 26 pt each, from y 700 down (window y up),
    // x 0…220: row 0 is the top one.
    func columnRows() -> [(minX: Double, maxX: Double)] {
        (0..<3).map { i in
            let maxY = 700.0 - Double(i) * 26, minY = maxY - 24
            return TabStripAxis.vertical.alongRange(minX: 8, minY: minY, maxX: 212, maxY: maxY)
        }
    }

    @Test func horizontalIsTheStripAsBefore() {
        let a = TabStripAxis.horizontal
        #expect(a.along(x: 30, y: 800) == 30)
        #expect(a.across(x: 30, y: 800) == 800)
        #expect(a.alongRange(minX: 10, minY: 5, maxX: 90, maxY: 30) == (10, 90))
        #expect(a.acrossRange(minX: 10, minY: 5, maxX: 90, maxY: 30) == (5, 30))
    }

    @Test func verticalRunsTopToBottom() {
        let rows = columnRows()
        // Tab order grows downwards: each row's range is past the one above.
        #expect(rows[0].maxX < rows[1].minX && rows[1].maxX < rows[2].minX)
        #expect(rows.allSatisfy { $0.minX < $0.maxX })
        let a = TabStripAxis.vertical
        #expect(a.along(x: 100, y: 700) < a.along(x: 100, y: 600), "higher on screen comes first")
        #expect(a.across(x: 100, y: 600) == 100)
    }

    @Test func draggingDownAColumnReorders() {
        let a = TabStripAxis.vertical
        let rows = columnRows()
        let none = [false, false, false]
        // Top row dragged below the middle of the second one: second place.
        let y1 = 700.0 - 26 - 13 - 2 // just under row 1's middle
        #expect(TabReorder.dropIndex(dragging: 0, pointerX: a.along(x: 100, y: y1), frames: rows, pinned: none) == 1)
        // Still above row 1's middle: stays first.
        #expect(TabReorder.dropIndex(dragging: 0, pointerX: a.along(x: 100, y: 700 - 26 - 5), frames: rows, pinned: none) == 0)
        // Far below the last row: last.
        #expect(TabReorder.dropIndex(dragging: 0, pointerX: a.along(x: 100, y: 100), frames: rows, pinned: none) == 2)
        // Bottom row dragged above the top: first, but never into a pinned block.
        #expect(TabReorder.dropIndex(dragging: 2, pointerX: a.along(x: 100, y: 760), frames: rows, pinned: none) == 0)
        #expect(TabReorder.dropIndex(dragging: 2, pointerX: a.along(x: 100, y: 760), frames: rows, pinned: [true, false, false]) == 1)
        // Landing in another window's column.
        #expect(TabReorder.insertionIndex(pointerX: a.along(x: 100, y: 660), frames: rows, pinned: none, isPinned: false) == 2)
    }

    @Test func tearOffIsSidewaysForAColumn() {
        let column = (minX: 0.0, minY: 40.0, maxX: 220.0, maxY: 720.0)
        let a = TabStripAxis.vertical
        #expect(!a.isTearOff(x: 150, y: 2000, strip: column), "up or down the column never tears off")
        #expect(!a.isTearOff(x: 250, y: 400, strip: column), "just past the edge reorders")
        #expect(a.isTearOff(x: 220 + TabReorder.tearOffDistance + 1, y: 400, strip: column))
        #expect(a.isTearOff(x: -TabReorder.tearOffDistance - 1, y: 400, strip: column))
        // The strip is unchanged: above or below it.
        let strip = (minX: 78.0, minY: 790.0, maxX: 1200.0, maxY: 816.0)
        #expect(TabStripAxis.horizontal.isTearOff(x: 100, y: 790 - TabReorder.tearOffDistance - 1, strip: strip))
        #expect(!TabStripAxis.horizontal.isTearOff(x: 5000, y: 800, strip: strip))
    }

    @Test func overAColumnNeedsToBeBesideIt() {
        let column = (minX: 0.0, minY: 40.0, maxX: 220.0, maxY: 720.0)
        let a = TabStripAxis.vertical
        #expect(a.isOverStrip(x: 100, y: 400, strip: column))
        #expect(a.isOverStrip(x: 225, y: 400, strip: column), "a little past the edge still lands")
        #expect(!a.isOverStrip(x: 600, y: 400, strip: column), "over the page: not a drop")
        #expect(!a.isOverStrip(x: 100, y: 5, strip: column), "below the column")
        let strip = (minX: 78.0, minY: 790.0, maxX: 1200.0, maxY: 816.0)
        #expect(TabStripAxis.horizontal.isOverStrip(x: 3000, y: 800, strip: strip), "a strip only checks y, as before")
        #expect(!TabStripAxis.horizontal.isOverStrip(x: 100, y: 700, strip: strip))
    }

    @Test func labelsHaveRoomInAColumn() {
        let long = String(repeating: "Long title ", count: 20)
        #expect(TabStripAxis.horizontal.label(title: long, host: nil, pinned: false).count == 28)
        #expect(TabStripAxis.vertical.label(title: long, host: nil, pinned: false).count == 120)
        #expect(TabStripAxis.horizontal.label(title: "Mail", host: "mail.example", pinned: true)
                == TabPinning.label(title: "Mail", host: "mail.example"))
        #expect(TabStripAxis.vertical.label(title: "Mail", host: "mail.example", pinned: true) == "Mail")
    }
}

@Suite struct TabColumnWidthTests {
    @Test func widthsStayInTheRange() {
        #expect(TabColumnWidth.clamped(250) == 250)
        #expect(TabColumnWidth.clamped(10) == TabColumnWidth.minimum)
        #expect(TabColumnWidth.clamped(9_999) == TabColumnWidth.maximum)
        #expect(TabColumnWidth.clamped(.nan) == TabColumnWidth.standard, "a broken default reads as the standard width")
        #expect(TabColumnWidth.clamped(.infinity) == TabColumnWidth.standard)
        #expect(TabColumnWidth.clamped(TabColumnWidth.standard) == TabColumnWidth.standard)
    }

    @Test func draggingMovesFromWhereItStarted() {
        #expect(TabColumnWidth.dragged(from: 220, dx: 40) == 260)
        #expect(TabColumnWidth.dragged(from: 220, dx: -30) == 190)
        #expect(TabColumnWidth.dragged(from: 220, dx: -500) == TabColumnWidth.minimum)
        #expect(TabColumnWidth.dragged(from: 380, dx: 100) == TabColumnWidth.maximum)
    }

    @Test func draggingNarrowSnapsShutAndKeepsTheWidthToReopenAt() {
        // A bit narrower than the minimum: stops at the minimum, still open.
        #expect(TabColumnWidth.dragged(from: 220, startCollapsed: false, dx: -80) == (160, false))
        // Past the snap point: collapsed, the old width kept.
        let shut = TabColumnWidth.dragged(from: 260, startCollapsed: false, dx: -200)
        #expect(shut.collapsed && shut.width == 260)
        #expect(TabColumnWidth.shown(width: shut.width, collapsed: true) == TabColumnWidth.collapsed)
        // From collapsed: a small move stays shut, a real drag opens it.
        #expect(TabColumnWidth.dragged(from: 260, startCollapsed: true, dx: 30) == (260, true))
        #expect(TabColumnWidth.dragged(from: 260, startCollapsed: true, dx: 70) == (160, false))
        #expect(TabColumnWidth.dragged(from: 260, startCollapsed: true, dx: 200) == (252, false))
        #expect(TabColumnWidth.dragged(from: 260, startCollapsed: true, dx: 900) == (TabColumnWidth.maximum, false))
        #expect(TabColumnWidth.dragged(from: 260, startCollapsed: false, dx: .nan) == (260, false))
        #expect(TabColumnWidth.shown(width: 9_999, collapsed: false) == TabColumnWidth.maximum)
        #expect(TabColumnWidth.collapsed < TabColumnWidth.collapseBelow && TabColumnWidth.collapseBelow < TabColumnWidth.minimum)
    }

    @Test func aCollapsedColumnShowsLetters() {
        #expect(TabStripAxis.vertical.label(title: "Mail", host: "mail.example", pinned: false, compact: true) == "M")
        #expect(TabStripAxis.vertical.label(title: "", host: "www.wikipedia.org", pinned: true, compact: true) == "W")
        #expect(TabStripAxis.vertical.label(title: "Mail", host: nil, pinned: false) == "Mail")
        #expect(TabStripAxis.horizontal.label(title: "Mail", host: nil, pinned: false, compact: true) == "Mail",
                "the top strip ignores the column's state")
    }
}
