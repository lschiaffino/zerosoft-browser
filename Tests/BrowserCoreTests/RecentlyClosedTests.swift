import Foundation
import Testing
@testable import BrowserCore

@Suite struct RecentlyClosedTests {
    func d(_ s: Double) -> Date { Date(timeIntervalSince1970: s) }

    func names(_ items: [RecentlyClosed.Item<String, String>]) -> [String] {
        items.map { item in
            switch item {
            case .tab(let t): return "tab:\(t)"
            case .window(let w): return "window:\(w)"
            }
        }
    }

    @Test func newestFirstMixingTabsAndWindows() {
        let items = RecentlyClosed.items(tabs: [("a", d(1)), ("c", d(3)), ("e", d(5))],
                                         windows: [("B", d(2)), ("D", d(4))])
        #expect(names(items) == ["tab:e", "window:D", "tab:c", "window:B", "tab:a"])
    }

    @Test func inputOrderDoesNotMatter() {
        let items = RecentlyClosed.items(tabs: [("c", d(3)), ("a", d(1))], windows: [("D", d(4)), ("B", d(2))])
        #expect(names(items) == ["window:D", "tab:c", "window:B", "tab:a"])
    }

    @Test func aTieKeepsTheTabFirstAsShiftCommandTDoes() {
        let items = RecentlyClosed.items(tabs: [("a", d(1))], windows: [("B", d(1))])
        #expect(names(items) == ["tab:a", "window:B"])
        #expect(ClosedWindows.next(lastTab: d(1), lastWindow: d(1)) == .tab)
    }

    @Test func privateWindowsNeverListNormalWindows() {
        let items = RecentlyClosed.items(tabs: [("a", d(1))], windows: [("B", d(2))], windowsAllowed: false)
        #expect(names(items) == ["tab:a"])
        let none = RecentlyClosed.items(tabs: [(String, Date)](), windows: [("B", d(2))], windowsAllowed: false)
        #expect(none.isEmpty)
    }

    @Test func cappedAtTheLimit() {
        let tabs = (0..<20).map { ("t\($0)", d(Double($0))) }
        let wins = (0..<5).map { ("w\($0)", d(Double($0) + 0.5)) }
        let items = RecentlyClosed.items(tabs: tabs, windows: wins)
        #expect(items.count == RecentlyClosed.limit)
        #expect(names(items).first == "tab:t19")
        #expect(names(RecentlyClosed.items(tabs: tabs, windows: wins, limit: 3)) == ["tab:t19", "tab:t18", "tab:t17"])
        #expect(RecentlyClosed.items(tabs: tabs, windows: wins, limit: 0).isEmpty)
        #expect(RecentlyClosed.items(tabs: tabs, windows: wins, limit: -1).isEmpty)
    }

    @Test func emptyWhenNothingClosed() {
        #expect(RecentlyClosed.items(tabs: [(String, Date)](), windows: [(String, Date)]()).isEmpty)
    }

    @Test func windowTitles() {
        #expect(RecentlyClosed.windowTitle(front: "Golf club", count: 1) == "Golf club")
        #expect(RecentlyClosed.windowTitle(front: "Golf club", count: 2) == "Golf club and 1 More Tab")
        #expect(RecentlyClosed.windowTitle(front: "Golf club", count: 5) == "Golf club and 4 More Tabs")
        #expect(RecentlyClosed.windowTitle(front: "Golf club", count: 0) == "Golf club")
        let long = String(repeating: "x", count: 80)
        let t = RecentlyClosed.windowTitle(front: long, count: 3, maxLength: 50)
        #expect(t == String(repeating: "x", count: 49) + "… and 2 More Tabs")
    }

    @Test func reopenAllOnlyWithTwoOrMore() {
        #expect(RecentlyClosed.reopenAllTitle(closedTabs: 0) == nil)
        #expect(RecentlyClosed.reopenAllTitle(closedTabs: 1) == nil)
        #expect(RecentlyClosed.reopenAllTitle(closedTabs: 2) == "Reopen All 2 Tabs")
        #expect(RecentlyClosed.reopenAllTitle(closedTabs: 20) == "Reopen All 20 Tabs")
    }

    @Test func popAllIsNewestFirstAndEmpties() {
        var s = ClosedTabStack<Int>(limit: 3)
        for i in 1...5 { s.push(i) }
        let all = s.popAll()
        #expect(all == [5, 4, 3])
        #expect(s.isEmpty)
        #expect(s.popAll().isEmpty)
    }

    /// Undone newest first, each closed tab lands back in its own place.
    @Test func popAllOrderRestoresPlaces() {
        var tabs = ["a", "b", "c", "d", "e"]
        var s = ClosedTabStack<(index: Int, name: String)>()
        for name in ["b", "d", "a"] {
            let i = tabs.firstIndex(of: name)!
            tabs.remove(at: i)
            s.push((i, name))
        }
        #expect(tabs == ["c", "e"])
        for c in s.popAll() { tabs.insert(c.name, at: min(c.index, tabs.count)) }
        #expect(tabs == ["a", "b", "c", "d", "e"])
    }
}
