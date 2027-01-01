import Foundation
import Testing
@testable import BrowserCore

@Suite struct TabGroupsCollapseTests {
    typealias G = TabGroups
    let a = "a", b = "b"

    @Test func aCollapsedGroupHidesItsTabsButTheOneInFront() {
        let groups: [String?] = [nil, a, a, a, nil, b, b]
        #expect(G.hidden(groups, collapsed: [a], current: 0) == [false, true, true, true, false, false, false])
        #expect(G.hidden(groups, collapsed: [a], current: 2) == [false, true, false, true, false, false, false],
                "the tab in front stays shown")
        #expect(G.hidden(groups, collapsed: [a, b], current: nil) == [false, true, true, true, false, true, true])
        #expect(G.hidden(groups, collapsed: [], current: 0) == Array(repeating: false, count: 7), "nothing collapsed: all shown")
        let none = G.hidden([String?](), collapsed: [a], current: 0)
        #expect(none == [])
    }

    @Test func tabCyclingSkipsHiddenTabs() {
        // 0 | a: 1 2 3 (hidden) | 4
        let h = [false, true, true, true, false]
        #expect(G.cycle(from: 0, offset: 1, hidden: h) == 4)
        #expect(G.cycle(from: 4, offset: 1, hidden: h) == 0, "wraps")
        #expect(G.cycle(from: 4, offset: -1, hidden: h) == 0)
        #expect(G.cycle(from: 0, offset: -1, hidden: h) == 4, "wraps backwards over the group")
        // The front tab of a collapsed group (shown) cycles out of it.
        #expect(G.cycle(from: 2, offset: 1, hidden: [false, true, false, true, false]) == 4)
        #expect(G.cycle(from: 2, offset: -1, hidden: [false, true, false, true, false]) == 0)
        #expect(G.cycle(from: 0, offset: 1, hidden: [false, true, true]) == nil, "nothing else shown")
        #expect(G.cycle(from: 0, offset: 1, hidden: [false]) == nil)
        #expect(G.cycle(from: 0, offset: 1, hidden: [false, false]) == 1)
        #expect(G.cycle(from: 5, offset: 1, hidden: [false]) == nil, "out of range")
        #expect(G.cycle(from: 0, offset: 0, hidden: [false, false]) == nil)
    }

    @Test func moveTabStepsOverAHiddenRunWhole() {
        // 0 1(current) | a: 2 3 4 (hidden) | 5
        let h = [false, false, true, true, true, false]
        #expect(G.stepOverHidden(from: 1, to: 2, hidden: h) == 4, "right: past the whole group, never into it")
        // Moved: [0, 2, 3, 4, 1, 5]: the tab sits after the group's last tab.
        #expect(TabReorder.moved(Array(0...5), from: 1, to: 4) == [0, 2, 3, 4, 1, 5])
        // From the right: 5 moving left lands before the group's first tab.
        let h2 = [false, true, true, true, false]
        #expect(G.stepOverHidden(from: 4, to: 3, hidden: h2) == 1)
        #expect(TabReorder.moved(Array(0...4), from: 4, to: 1) == [0, 4, 1, 2, 3])
        // A shown neighbour: the plain step.
        #expect(G.stepOverHidden(from: 0, to: 1, hidden: h) == 1)
        #expect(G.stepOverHidden(from: 5, to: 6, hidden: h) == 6, "out of range: unchanged (the caller's step checks it)")
    }

    @Test func aDropNeverLandsInsideACollapsedGroup() {
        // 0 | a: 1 2 3 4 | 5
        let groups: [String?] = [nil, a, a, a, a, nil]
        #expect(G.outsideCollapsed(2, groups: groups, collapsed: [a], own: nil) == 1, "nearer the start: before the group")
        #expect(G.outsideCollapsed(4, groups: groups, collapsed: [a], own: nil) == 5, "nearer the end: after it")
        #expect(G.outsideCollapsed(3, groups: groups, collapsed: [a], own: nil) == 5, "a tie: after")
        #expect(G.outsideCollapsed(1, groups: groups, collapsed: [a], own: nil) == 1, "at its edges: unchanged")
        #expect(G.outsideCollapsed(5, groups: groups, collapsed: [a], own: nil) == 5)
        #expect(G.outsideCollapsed(3, groups: groups, collapsed: [], own: nil) == 3, "an expanded group: a drop may join it")
        #expect(G.outsideCollapsed(3, groups: groups, collapsed: [a], own: a) == 3, "its own group's tab moves inside it")
        // A group at the very start, then another right after it.
        let g2: [String?] = [a, a, b, b]
        #expect(G.outsideCollapsed(1, groups: g2, collapsed: [a, b], own: nil) == 2)
        #expect(G.outsideCollapsed(2, groups: g2, collapsed: [a, b], own: nil) == 2, "between two groups: stays")
        #expect(G.outsideCollapsed(3, groups: g2, collapsed: [a, b], own: nil) == 4)
        #expect(G.outsideCollapsed(0, groups: g2, collapsed: [a], own: nil) == 0)
        #expect(G.outsideCollapsed(9, groups: g2, collapsed: [a], own: nil) == 9, "out of range: unchanged")
    }

    @Test func closingPrefersATabThatIsShown() {
        #expect(G.successor(candidates: [1, 0, 0, 1, 2], hidden: [false, true, false]) == 0)
        #expect(G.successor(candidates: [1, 0], hidden: [false, false]) == 1, "the usual order when all are shown")
        #expect(G.successor(candidates: [0, 1], hidden: [true, true]) == 0, "only hidden ones left: the first")
        #expect(G.successor(candidates: [-1, 5], hidden: [false]) == nil)
    }

    @Test func aCollapsedChipSaysHowManyTabs() {
        #expect(G.collapsedLabel(name: "Work", count: 3) == "Work · 3")
        #expect(G.collapsedLabel(name: "", count: 12) == "12")
    }

    @Test func collapsedIsSavedAndAnExpandedGroupWritesAsBefore() throws {
        let groups = [SessionSnapshot.GroupEntry(name: "Work", color: .blue, collapsed: true),
                      SessionSnapshot.GroupEntry(name: "Play", color: .red)]
        let tabs = [SessionSnapshot.TabEntry(url: "https://example.com/0", title: nil, pinned: false, group: 0),
                    SessionSnapshot.TabEntry(url: "https://example.com/1", title: nil, pinned: false, group: 1)]
        let data = try SessionSnapshot(windows: [SessionSnapshot.Window(tabs: tabs, selected: 0, groups: groups)]).encoded()
        let back = try #require(SessionSnapshot.decode(data)?.windows.first?.groups)
        #expect(back.map(\.collapsed) == [true, false])
        let json = String(decoding: data, as: UTF8.self)
        #expect(json.components(separatedBy: "collapsed").count == 2, "only the collapsed group writes the key")
    }

    @Test func anEditedCollapsedValueReadsAsExpanded() throws {
        let json = #"{"version":1,"windows":[{"selected":0,"groups":[{"name":"A","color":"red","collapsed":"yes"},{"name":"B","color":"blue","collapsed":1}],"tabs":[{"url":"https://example.com/0","group":0},{"url":"https://example.com/1","group":1}]}]}"#
        let g = try #require(SessionSnapshot.decode(Data(json.utf8))?.windows.first?.groups)
        #expect(g.map(\.collapsed) == [false, false])
        #expect(g.map(\.name) == ["A", "B"], "the rest of the group still reads")
    }
}
