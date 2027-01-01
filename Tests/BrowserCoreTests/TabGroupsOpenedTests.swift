import Foundation
import Testing
@testable import BrowserCore

@Suite struct TabGroupsOpenedTests {
    typealias G = TabGroups
    let a = "a", b = "b"

    @Test func aLinkFromTheGroupsLastTabJoinsIt() {
        // 0 | a: 1 2 | new(3) | 4
        let groups: [String?] = [nil, a, a, nil, nil]
        #expect(G.groupForOpened(groups, at: 3, opener: 2) == a, "just past the group, opened from its last tab")
        #expect(G.groupForOpened(groups, at: 3, opener: 1) == a, "opened from any of its tabs")
        #expect(G.groupAfterMove(groups, at: 3, own: nil) == nil, "the old rule left it out")
    }

    @Test func insideOrAtTheFirstEdge() {
        #expect(G.groupForOpened([a, nil, a], at: 1, opener: 0) == a, "inside its group")
        #expect(G.groupForOpened([nil, nil, a], at: 1, opener: 2) == a, "just before the group")
    }

    @Test func theOpenersGroupWinsAtASeam() {
        // a: 0 | new(1) | b: 2 3 — opened from a's tab: a, never b.
        let groups: [String?] = [a, nil, b, b]
        #expect(G.groupForOpened(groups, at: 1, opener: 0) == a)
        #expect(G.groupForOpened([a, nil, b], at: 1, opener: 2) == b, "and from b's tab: b")
    }

    @Test func farAwayOrNoGroupKeepsTheUsualRule() {
        // The opener's last link tab was dragged away: the new tab lands past it.
        let groups: [String?] = [a, a, nil, nil, nil]
        #expect(G.groupForOpened(groups, at: 3, opener: 0) == nil, "not next to the opener's group")
        #expect(G.groupForOpened([nil, b, nil, b], at: 2, opener: 0) == b, "between two of another group's tabs: that one (a run is never split)")
        #expect(G.groupForOpened([a, nil, nil], at: 1, opener: 2) == nil, "an ungrouped opener next to a group: not joined")
        #expect(G.groupForOpened([a, nil], at: 1, opener: nil) == nil, "no opener")
        #expect(G.groupForOpened([a, a], at: 1, opener: 1) == nil, "itself as opener is ignored (its own entry is never its group)")
        #expect(G.groupForOpened([a, nil], at: 1, opener: 9) == nil, "opener out of range")
        #expect(G.groupForOpened([a], at: 4, opener: 0) == nil, "out of range")
    }

    @Test func newTabInGroupGoesAfterItsLastTab() {
        #expect(G.newTabPlace([nil, a, a, b, nil], group: a) == 3, "after a's last tab, before b")
        #expect(G.newTabPlace([nil, a, a, b], group: b) == 4, "a group at the end: the end")
        #expect(G.newTabPlace([nil, a], group: b) == nil, "a group without tabs")
        // There, the rule for a tab without an opener leaves it out: the app sets its group itself.
        #expect(G.groupForOpened([nil, a, a, nil, b], at: 3, opener: nil) == nil)
    }

    @Test func aTabsPlaceCountsOnlyShownTabs() {
        // 0 | collapsed: 1 (front) 2 3 hidden | 4
        let hidden = [false, false, true, true, false]
        #expect(G.shownPlace(4, hidden: hidden) == (3, 3), "past a collapsed group: 3 of 3, not 5 of 5")
        #expect(G.shownPlace(1, hidden: hidden) == (2, 3), "the group's tab in front")
        #expect(G.shownPlace(0, hidden: hidden) == (1, 3))
        #expect(G.shownPlace(2, hidden: hidden) == (3, 5), "a hidden tab: among all")
        #expect(G.shownPlace(2, hidden: [false, false, false]) == (3, 3), "nothing hidden")
        #expect(G.shownPlace(4, hidden: [false]) == (5, 5), "out of step: among all")
    }
}
