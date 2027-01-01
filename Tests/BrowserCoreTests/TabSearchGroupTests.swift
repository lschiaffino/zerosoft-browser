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
        let items = [item(1, "Budget", group: "Blue group"), item(2, "Recipes")]
        #expect(TabSearch.rank(items, query: "blue").map(\.id) == [1])
        #expect(TabSearch.score(words: ["cafe"], title: "x", address: "", group: "Café") == 3, "folded like titles (a start: 3)")
        #expect(TabSearch.score(words: ["x"], title: "y", address: "", group: "") == nil, "no group: nothing to match")
    }

    @Test func aRowSaysItsGroup() {
        #expect(TabSearch.groupDetail(name: "Work", color: "Blue") == "Group Work")
        #expect(TabSearch.groupDetail(name: "", color: "Blue") == "Blue group")
        #expect(TabSearch.groupDetail(name: "Work", color: "Blue", collapsed: true) == "Group Work, collapsed")
        #expect(TabSearch.groupDetail(name: "", color: "") == "")
    }
}
