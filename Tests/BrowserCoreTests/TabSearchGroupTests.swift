import Foundation
import Testing
@testable import BrowserCore

@Suite struct TabSearchGroupTests {
    typealias I = TabSearch.Item<Int>
    let now = Date(timeIntervalSince1970: 1_000_000)
    func item(_ id: Int, _ title: String, group: String = "", ago: Double = 0) -> I {
        I(id: id, title: title, url: URL(string: "https://example.com/\(id)"), lastActive: now.addingTimeInterval(-ago), group: group)
    }

    @Test func aGroupsNameFindsItsTabs() {
        let items = [item(1, "Budget", group: "Work"), item(2, "Recipes"), item(3, "Notes", group: "Work", ago: 5)]
        #expect(TabSearch.rank(items, query: "work").map(\.id) == [1, 3], "both tabs of the Work group, most recent first")
        #expect(TabSearch.rank(items, query: "work notes").map(\.id) == [3], "a group word and a title word together")
        #expect(TabSearch.rank(items, query: "recipes work").isEmpty, "every word must match the title, address or group")
    }

    @Test func theTitleStillCountsMost() {
        // "Work" in one tab's title beats "Work" as another tab's group.
        let items = [item(1, "Budget", group: "Work"), item(2, "Work schedule", ago: 10)]
        #expect(TabSearch.rank(items, query: "work").map(\.id) == [2, 1])
    }

    @Test func anUnnamedGroupIsFoundByItsColor() {
        let items = [item(1, "Budget", group: "Blue group"), item(2, "Recipes"), item(3, "Plan", group: "Group Work", ago: 5)]
        #expect(TabSearch.rank(items, query: "blue").map(\.id) == [1])
        #expect(TabSearch.rank(items, query: "group").map(\.id) == [3, 1], "\"group\" finds what every grouped row says (a start ranks first)")
        #expect(TabSearch.score(words: ["cafe"], title: "x", address: "", group: "Café") == 3, "folded like titles (a start: 3)")
        #expect(TabSearch.score(words: ["x"], title: "y", address: "", group: "") == nil, "no group: nothing to match")
    }

    /// Every tab in a group with a long, matching name: a keystroke stays fast.
    @Test func fastWithGroupsOnEveryTab() {
        let long = String(repeating: "work é ", count: 200) // capped at 300 characters
        let items = (0..<1_000).map { i in
            I(id: i, title: "Page \(i) about things", url: URL(string: "https://example.com/\(i)"),
              lastActive: now.addingTimeInterval(-Double(i)), group: i % 2 == 0 ? long : "Group \(i % 40)")
        }
        let queries = ["w", "wo", "wor", "work", "work e", "group 1", "zzzz"]
        let start = Date()
        for q in queries { _ = TabSearch.rank(items, query: q) }
        let perKeystroke = Date().timeIntervalSince(start) / Double(queries.count) * 1000
        print("TabSearch with groups: \(String(format: "%.2f", perKeystroke)) ms per keystroke over 1,000 tabs")
        #expect(perKeystroke < 25, "per keystroke \(perKeystroke) ms")
    }

    @Test func aRowSaysItsGroup() {
        #expect(TabSearch.groupDetail(name: "Work", color: "Blue") == "Group Work")
        #expect(TabSearch.groupDetail(name: "", color: "Blue") == "Blue group")
        #expect(TabSearch.groupDetail(name: "Work", color: "Blue", collapsed: true) == "Group Work, collapsed")
        #expect(TabSearch.groupDetail(name: "", color: "") == "")
    }
}
