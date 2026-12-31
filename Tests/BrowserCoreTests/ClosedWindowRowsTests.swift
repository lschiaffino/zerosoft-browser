import Foundation
import Testing
@testable import BrowserCore

/// Search Tabs ▸ Recently Closed: a closed window's tabs give one row.
@Suite struct ClosedWindowRowsTests {
    /// Closed tabs "a", "b"; window W with tabs w1, w2, w3; window V with v1.
    let groups: [String: String] = ["w1": "W", "w2": "W", "w3": "W", "v1": "V"]

    @Test func oneRowPerWindowAtItsBestTab() {
        let ranked = ["w2", "a", "w1", "v1", "b", "w3"]
        #expect(TabSearch.firstPerGroup(ranked, group: { groups[$0] }, limit: 10) == ["w2", "a", "v1", "b"])
    }

    @Test func limitCountsRowsNotTabs() {
        let ranked = ["w1", "w2", "w3", "a", "b"]
        #expect(TabSearch.firstPerGroup(ranked, group: { groups[$0] }, limit: 2) == ["w1", "a"])
        #expect(TabSearch.firstPerGroup(ranked, group: { groups[$0] }, limit: 0) == [])
    }

    @Test func standaloneIdsAreKept() {
        #expect(TabSearch.firstPerGroup(["a", "b"], group: { _ in nil as String? }, limit: 5) == ["a", "b"])
    }

    @Test func aWindowMatchesByAnyOfItsTabs() {
        let t = Date(timeIntervalSince1970: 5)
        let items: [TabSearch.Item<String>] = [
            .init(id: "w1", title: "Alpha docs", url: URL(string: "https://docs.alpha.example/"), lastActive: t),
            .init(id: "w2", title: "Golf club", url: URL(string: "https://golf.example/"), lastActive: t),
            .init(id: "a", title: "Bravo weather", url: URL(string: "https://weather.example/"), lastActive: t.addingTimeInterval(4)),
        ]
        let ids = TabSearch.rank(items, query: "golf", limit: 50).map(\.id)
        #expect(TabSearch.firstPerGroup(ids, group: { groups[$0] }, limit: 10) == ["w2"])
    }
}
