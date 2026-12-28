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
        b.add(URL(string: "https://ads.example/"), title: "Digital marketing", at: now)
        return b
    }

    func titles(_ m: [Bookmarks.Match]) -> [String] { m.map(\.bookmark.title) }

    @Test func addressPrefixRanksFirstThenWordThenAnywhere() {
        let s = sample().suggestions(for: "git")
        #expect(titles(s) == ["Swift on GitHub", "A git client in 500 lines", "Digital marketing"])
        #expect(s.map(\.strong) == [true, true, false])
    }

    @Test func schemeWwwAndCaseAreIgnored() {
        #expect(sample().suggestions(for: "HTTPS://www.GitHub.com/swift").first?.bookmark.title == "Swift on GitHub")
    }

    @Test func pathsMatchInAnyCaseAndDecoded() {
        var b = Bookmarks()
        b.add(URL(string: "https://example.com/Docs/Guide"), title: "Guide", at: now)
        b.add(URL(string: "https://example.com/caf%C3%A9"), title: "Menu", at: now)
        #expect(b.suggestions(for: "example.com/docs").first.map { $0.bookmark.title == "Guide" && $0.strong } == true)
        #expect(b.suggestions(for: "café").first?.bookmark.title == "Menu")
    }

    @Test func everyTermMustMatchNameOrAddress() {
        let b = sample()
        #expect(titles(b.suggestions(for: "swift closures")) == ["Closures — The Swift Programming Language"])
        #expect(b.suggestions(for: "bank nothing").isEmpty)
        #expect(b.suggestions(for: "   ").isEmpty)
        #expect(b.suggestions(for: "swift", limit: 0).isEmpty)
    }

    @Test func newestFirstWithinARankAndLimit() {
        var b = Bookmarks()
        for i in 0..<5 { b.add(URL(string: "https://site\(i).test/"), title: "Site \(i)", at: now) }
        #expect(titles(b.suggestions(for: "site", limit: 3)) == ["Site 4", "Site 3", "Site 2"])
    }

    @Test func mergeDropsHistoryRowsForShownBookmarks() {
        let marks = sample().suggestions(for: "swift", limit: 10)
        let pages = [
            HistoryEntry(url: "https://www.github.com/swiftlang/swift", title: "dupe", visits: 3, typed: 1, lastVisit: now),
            HistoryEntry(url: "https://docs.swift.org/guide", title: "dupe without fragment", visits: 1, typed: 0, lastVisit: now),
            HistoryEntry(url: "https://swift.org/", title: "Swift.org", visits: 1, typed: 0, lastVisit: now),
        ]
        let m = Bookmarks.merge(bookmarks: marks, pages: pages, total: 7)
        #expect(m.strong.count == 2 && m.weak.isEmpty)
        #expect(m.pages.map(\.url) == ["https://swift.org/"])
    }

    @Test func weakBookmarkMatchesGoAfterHistory() {
        let marks = sample().suggestions(for: "git")
        let pages = [HistoryEntry(url: "https://gitlab.com/", title: "GitLab", visits: 9, typed: 5, lastVisit: now)]
        let m = Bookmarks.merge(bookmarks: marks, pages: pages, total: 7)
        #expect(m.strong.map(\.title) == ["Swift on GitHub", "A git client in 500 lines"])
        #expect(m.pages.map(\.url) == ["https://gitlab.com/"])
        #expect(m.weak.map(\.title) == ["Digital marketing"])
    }

    @Test func mergeRespectsCaps() {
        var b = Bookmarks()
        for i in 0..<6 { b.add(URL(string: "https://a\(i).test/"), title: "A\(i)", at: now) }
        let marks = b.suggestions(for: "a", limit: 6)
        let pages = (0..<10).map { HistoryEntry(url: "https://h\($0).test/", title: nil, visits: 1, typed: 0, lastVisit: now) }
        let m = Bookmarks.merge(bookmarks: marks, pages: pages, total: 7)
        #expect(m.strong.count == 3 && m.pages.count == 4 && m.weak.isEmpty)
        let none = Bookmarks.merge(bookmarks: [], pages: pages, total: 7)
        #expect(none.strong.isEmpty && none.pages.count == 7)
    }

    @Test func directlyDecodedListIsIndexed() throws {
        let data = try sample().encoded()
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        var b = try d.decode(Bookmarks.self, from: data)
        #expect(b.bookmark(for: URL(string: "https://bank.example/login")) != nil)
        #expect(b.suggestions(for: "bank").first?.bookmark.title == "My Bank")
        let before = b.count
        b.add(URL(string: "https://bank.example/login"), title: "again", at: now)
        #expect(b.count == before, "no duplicate after a direct decode")
    }

    @Test func fastWithManyBookmarks() {
        var b = Bookmarks()
        for i in 0..<Bookmarks.maxCount { b.add(URL(string: "https://host\(i).test/page/\(i)"), title: "Bookmark number \(i)", at: now) }
        let start = Date()
        for q in ["h", "host9", "number 77", "zzz", "page", "bookmark"] { _ = b.suggestions(for: q) }
        let perQueryMs = Date().timeIntervalSince(start) * 1000 / 6
        print("bookmark suggestions: \(perQueryMs) ms per keystroke with 10k bookmarks")
        #expect(perQueryMs < 50, "\(perQueryMs) ms per keystroke with 10k bookmarks")
    }

    @Test func historyPageForACutWeakBookmarkStays() {
        var b = Bookmarks()
        b.add(URL(string: "https://x.test/a"), title: "has zz inside", at: now)  // a word starts with "zz": strong
        b.add(URL(string: "https://y.test/fizzbuzz"), title: "Fizz", at: now)
        b.add(URL(string: "https://w.test/buzzard"), title: "Bird", at: now)
        let marks = b.suggestions(for: "zz", limit: 3).filter { !$0.strong }
        #expect(marks.count == 2)
        let pages = (0..<6).map { HistoryEntry(url: "https://h\($0).test/zz", title: nil, visits: 1, typed: 0, lastVisit: now) }
            + [HistoryEntry(url: "https://y.test/fizzbuzz", title: "Fizz", visits: 9, typed: 3, lastVisit: now)]
        let m = Bookmarks.merge(bookmarks: marks, pages: pages, total: 7)
        #expect(m.pages.contains { $0.url == "https://y.test/fizzbuzz" }, "the page stays as history")
        #expect(m.pages.count + m.weak.count == 7)
        #expect(!m.weak.contains { $0.url == "https://y.test/fizzbuzz" })
    }

    @Test func decodeValidatesBeforeDedupingIds() throws {
        let id = UUID()
        let json = """
        {"version":1,"items":[
          {"id":"\(id)","url":"javascript:alert(1)","title":"bad","added":"2027-01-01T00:00:00Z"},
          {"id":"\(id)","url":"https://good.test/","title":"Good","added":"2027-01-01T00:00:00Z"}
        ]}
        """
        let b = try #require(Bookmarks.decode(Data(json.utf8), now: now))
        #expect(b.items.map(\.url) == ["https://good.test/"])
        #expect(b.suggestions(for: "good").count == 1)
    }
}
