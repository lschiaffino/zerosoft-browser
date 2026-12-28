import Foundation
import Testing
@testable import BrowserCore

@Suite struct BookmarkSuggestionsTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func sample() -> Bookmarks {
        var b = Bookmarks()
        b.add(URL(string: "https://www.github.com/swiftlang/swift"), title: "Swift on GitHub", at: now)
        b.add(URL(string: "https://docs.swift.org/guide#closures"), title: "Closures — The Swift Programming Language", at: now)
        b.add(URL(string: "https://news.example/item?id=7"), title: "A git client in 500 lines", at: now)
        b.add(URL(string: "https://bank.example/login"), title: "My Bank", at: now)
        return b
    }

    @Test func addressPrefixRanksFirst() {
        let s = sample().suggestions(for: "git")
        #expect(s.map(\.title) == ["Swift on GitHub", "A git client in 500 lines"])
    }

    @Test func schemeAndWwwAreIgnoredAndCaseToo() {
        #expect(sample().suggestions(for: "HTTPS://www.GitHub.com/swift").first?.title == "Swift on GitHub")
    }

    @Test func everyTermMustMatchNameOrAddress() {
        let b = sample()
        #expect(b.suggestions(for: "swift closures").map(\.title) == ["Closures — The Swift Programming Language"])
        #expect(b.suggestions(for: "bank nothing").isEmpty)
        #expect(b.suggestions(for: "   ").isEmpty)
        #expect(b.suggestions(for: "swift", limit: 0).isEmpty)
    }

    @Test func newestFirstWithinARankAndLimit() {
        var b = Bookmarks()
        for i in 0..<5 { b.add(URL(string: "https://site\(i).test/"), title: "Site \(i)", at: now) }
        #expect(b.suggestions(for: "site", limit: 3).map(\.title) == ["Site 4", "Site 3", "Site 2"])
    }

    @Test func mergeDropsHistoryRowsForShownBookmarks() {
        let b = sample()
        let marks = b.suggestions(for: "swift", limit: 10)
        let pages = [
            HistoryEntry(url: "https://www.github.com/swiftlang/swift", title: "dupe", visits: 3, typed: 1, lastVisit: now),
            HistoryEntry(url: "https://docs.swift.org/guide", title: "dupe without fragment", visits: 1, typed: 0, lastVisit: now),
            HistoryEntry(url: "https://swift.org/", title: "Swift.org", visits: 1, typed: 0, lastVisit: now),
        ]
        let m = Bookmarks.merge(bookmarks: marks, pages: pages, total: 7)
        #expect(m.bookmarks.count == 2)
        #expect(m.pages.map(\.url) == ["https://swift.org/"])
    }

    @Test func mergeRespectsCaps() {
        var b = Bookmarks()
        for i in 0..<6 { b.add(URL(string: "https://a\(i).test/"), title: "A\(i)", at: now) }
        let pages = (0..<10).map { HistoryEntry(url: "https://h\($0).test/", title: nil, visits: 1, typed: 0, lastVisit: now) }
        let m = Bookmarks.merge(bookmarks: b.items, pages: pages, total: 7)
        #expect(m.bookmarks.count == 3 && m.pages.count == 4)
        let none = Bookmarks.merge(bookmarks: [], pages: pages, total: 7)
        #expect(none.bookmarks.isEmpty && none.pages.count == 7)
    }

    @Test func fastWithManyBookmarks() {
        var b = Bookmarks()
        for i in 0..<Bookmarks.maxCount { b.add(URL(string: "https://host\(i).test/page/\(i)"), title: "Bookmark number \(i)", at: now) }
        let start = Date()
        for q in ["h", "host9", "number 77", "zzz", "page", "bookmark"] { _ = b.suggestions(for: q) }
        let perQueryMs = Date().timeIntervalSince(start) * 1000 / 6
        print("bookmark suggestions: \(perQueryMs) ms per keystroke with 10k bookmarks")
        #expect(perQueryMs < 150, "\(perQueryMs) ms per keystroke with 10k bookmarks")
    }
}
