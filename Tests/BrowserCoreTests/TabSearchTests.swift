import Foundation
import Testing
@testable import BrowserCore

@Suite struct TabSearchTests {
    typealias I = TabSearch.Item<Int>
    let now = Date(timeIntervalSince1970: 1_000_000)
    func item(_ id: Int, _ title: String, _ url: String, ago: Double = 0) -> I {
        I(id: id, title: title, url: URL(string: url), lastActive: now.addingTimeInterval(-ago))
    }

    @Test func emptyQueryListsAllByRecency() {
        let items = [item(1, "A", "https://a.com/", ago: 30), item(2, "B", "https://b.com/", ago: 0), item(3, "C", "https://c.com/", ago: 10)]
        #expect(TabSearch.rank(items, query: "").map(\.id) == [2, 3, 1])
        #expect(TabSearch.rank(items, query: "   ").map(\.id) == [2, 3, 1])
        #expect(TabSearch.rank(items, query: "", limit: 2).map(\.id) == [2, 3])
    }

    @Test func everyWordMustMatchTitleOrAddress() {
        let items = [item(1, "Swift Forums", "https://forums.swift.org/t/1"),
                     item(2, "Weather in Paris", "https://weather.example/paris"),
                     item(3, "Swift weather app", "https://github.com/x/y")]
        #expect(Set(TabSearch.rank(items, query: "swift").map(\.id)) == [1, 3])
        #expect(TabSearch.rank(items, query: "swift weather").map(\.id) == [3])
        #expect(TabSearch.rank(items, query: "github swift").map(\.id) == [3], "one word in the address, one in the title")
        #expect(TabSearch.rank(items, query: "nothing").isEmpty)
    }

    @Test func caseAndAccentsDontMatter() {
        let items = [item(1, "Café Tortoni — Buenos Aires", "https://cafe.example/"),
                     item(2, "MÜNCHEN Wetter", "https://wetter.de/")]
        #expect(TabSearch.rank(items, query: "cafe tortoni").map(\.id) == [1])
        #expect(TabSearch.rank(items, query: "CAFÉ").map(\.id) == [1])
        #expect(TabSearch.rank(items, query: "munchen").map(\.id) == [2])
    }

    @Test func startsBeatWordStartsBeatSubstrings() {
        let items = [item(1, "Unrelated page","https://x.example/redocs", ago: 0),   // substring in the address only
                     item(2, "Read the docs", "https://y.example/", ago: 5),          // word start in the title
                     item(3, "Docs home", "https://z.example/", ago: 9),              // title start
                     item(4, "Adocsy", "https://w.example/", ago: 1)]                 // substring in the title
        #expect(TabSearch.rank(items, query: "docs").map(\.id) == [3, 2, 4, 1])
    }

    @Test func tiesGoToTheMostRecent() {
        let items = [item(1, "Issue 10", "https://github.com/a", ago: 50), item(2, "Issue 11", "https://github.com/b", ago: 5)]
        #expect(TabSearch.rank(items, query: "issue").map(\.id) == [2, 1])
    }

    @Test func addressIsHostAndPathOnly() {
        #expect(TabSearch.address(URL(string: "https://www.Example.com/Path/x?token=secret#frag")) == "example.com/path/x")
        #expect(TabSearch.address(URL(string: "https://example.com/")) == "example.com")
        #expect(TabSearch.address(nil) == "")
        #expect(TabSearch.address(URL(string: "about:blank")) == "")
        let items = [item(1, "Login", "https://bank.example/login?session=abc123#q=zzz")]
        #expect(TabSearch.rank(items, query: "abc123").isEmpty, "the query string is never matched")
        #expect(TabSearch.rank(items, query: "zzz").isEmpty, "the fragment is never matched")
        #expect(TabSearch.rank(items, query: "bank login").map(\.id) == [1])
        #expect(TabSearch.shownHost(URL(string: "https://www.Example.com/a")) == "example.com")
    }

    @Test func longQueriesAreCapped() {
        let w = TabSearch.words(String(repeating: "a ", count: 500))
        #expect(w.count == TabSearch.maxWords)
        #expect(TabSearch.words(String(repeating: "x", count: 5_000)).first?.count == TabSearch.maxQueryLength)
    }

    @Test func wordScores() {
        #expect(TabSearch.wordScore("ab", in: "abc") == 3)
        #expect(TabSearch.wordScore("bc", in: "a bc") == 2)
        #expect(TabSearch.wordScore("bc", in: "abc bcd") == 2, "a later word start counts")
        #expect(TabSearch.wordScore("bc", in: "abc") == 1)
        #expect(TabSearch.wordScore("zz", in: "abc") == nil)
        #expect(TabSearch.wordScore("", in: "abc") == nil)
        #expect(TabSearch.wordScore("aa", in: "aaa") == 3, "overlapping matches don't loop")
    }

    @Test func scopeKeepsPrivateWindowsApart() {
        // (id, private)
        let all = [(1, false), (2, true), (3, false), (4, true)]
        func scope(_ w: (Int, Bool)) -> [Int] {
            TabSearch.scope(from: w, isPrivate: { $0.1 }, all: all, same: { $0.0 == $1.0 }).map(\.0)
        }
        #expect(scope(all[0]) == [1, 3], "normal windows see every normal window, no private one")
        #expect(scope(all[2]) == [1, 3])
        #expect(scope(all[1]) == [2], "a private window sees only itself")
        #expect(scope(all[3]) == [4])
        #expect(TabSearch.scope(from: (9, false), isPrivate: { $0.1 }, all: all, same: { $0.0 == $1.0 }).map(\.0) == [9, 1, 3],
                "a window not yet listed still sees its own tabs")
    }

    @Test func fastWithManyTabs() {
        let words = ["github", "docs", "swift", "news", "weather", "mail", "maps", "café", "issue", "pull"]
        let items = (0..<1_000).map { i in
            item(i, "\(words[i % 10].capitalized) page \(i) — a fairly long title about \(words[(i / 10) % 10]) and more",
                 "https://www.\(words[(i / 7) % 10]).example/path/\(i)", ago: Double(i))
        }
        let queries = ["g", "gi", "git", "gith", "githu", "github", "github is", "github iss", "cafe", "zzzz"]
        let start = Date()
        for q in queries { _ = TabSearch.rank(items, query: q) }
        let perKeystroke = Date().timeIntervalSince(start) / Double(queries.count) * 1000
        print("TabSearch: \(String(format: "%.2f", perKeystroke)) ms per keystroke over 1,000 tabs")
        #expect(perKeystroke < 25,"per keystroke \(perKeystroke) ms")
    }

    /// A page sets its own path (pushState) and title: huge, non-ASCII ones
    /// with a match at every other character must not slow a keystroke.
    @Test func hostilePathsAndTitlesStayFast() {
        let path = "/" + String(repeating: "жa", count: 50_000)
        let title = String(repeating: "жa", count: 50_000)
        #expect(TabSearch.address(URL(string: "https://x.example" + path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)!)).count
                <= TabSearch.maxAddressLength)
        let items = (0..<200).map { i in
            item(i, title, "https://x.example" + path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)!, ago: Double(i))
        }
        let start = Date()
        let found = TabSearch.rank(items, query: "a")
        let ms = Date().timeIntervalSince(start) * 1000
        print("TabSearch: \(String(format: "%.2f", ms)) ms for one keystroke over 200 hostile tabs")
        #expect(found.count == 200, "still found (substring)")
        #expect(ms < 50, "hostile keystroke \(ms) ms")
    }
}

@Suite struct SwitchToTabTests {
    typealias I = TabSearch.Item<Int>
    let now = Date(timeIntervalSince1970: 1_000_000)
    func item(_ id: Int, _ title: String, _ url: String, ago: Double = 0) -> I {
        I(id: id, title: title, url: URL(string: url), lastActive: now.addingTimeInterval(-ago))
    }

    @Test func needsTwoCharactersAndSkipsTheCurrentTab() {
        let items = [item(1, "GitHub", "https://github.com/"), item(2, "GitLab", "https://gitlab.com/", ago: 5),
                     item(3, "Gizmo", "https://gizmo.example/", ago: 9)]
        #expect(TabSearch.switchCandidates(items, typed: "g", excluding: nil).isEmpty, "one letter matches nearly every tab")
        #expect(TabSearch.switchCandidates(items, typed: "  ", excluding: nil).isEmpty)
        #expect(TabSearch.switchCandidates(items, typed: "git", excluding: nil).map(\.id) == [1, 2])
        #expect(TabSearch.switchCandidates(items, typed: "git", excluding: 1).map(\.id) == [2], "never the tab the bar belongs to")
        #expect(TabSearch.switchCandidates(items, typed: "gi", excluding: nil, limit: 2).count == 2, "at most two rows")
    }

    @Test func typedAddressesMatchOnHostAndPath() {
        let items = [item(1, "Issue 42", "https://github.com/apple/swift/issues/42"), item(2, "Home", "https://example.com/")]
        #expect(TabSearch.switchCandidates(items, typed: "https://github.com/apple/swift", excluding: nil).map(\.id) == [1])
        #expect(TabSearch.switchCandidates(items, typed: "www.example.com", excluding: nil).map(\.id) == [2])
        #expect(TabSearch.switchCandidates(items, typed: "github.com/apple", excluding: nil).map(\.id) == [1])
    }

    @Test func samePageIgnoresOnlyTheFragment() {
        func u(_ s: String) -> URL? { URL(string: s) }
        #expect(TabSearch.samePage(u("https://Example.com/a#top"), u("https://example.com/a")))
        #expect(TabSearch.samePage(u("https://example.com"), u("https://example.com/")))
        #expect(!TabSearch.samePage(u("https://youtube.com/watch?v=1"), u("https://youtube.com/watch?v=2")), "another query is another page")
        #expect(!TabSearch.samePage(u("http://example.com/"), u("https://example.com/")))
        #expect(!TabSearch.samePage(u("https://example.com/a"), u("https://example.com/b")))
        #expect(!TabSearch.samePage(nil, nil))
        #expect(!TabSearch.samePage(u("about:blank"), u("about:blank")))
    }
}

@Suite struct ClosedTabStackRemoveTests {
    @Test func removesOneEntry() {
        var s = ClosedTabStack<String>(limit: 5)
        for x in ["a", "b", "c"] { s.push(x) }
        #expect(s.remove(at: 1) == "b")
        #expect(s.entries == ["a", "c"])
        #expect(s.remove(at: 7) == nil)
        #expect(s.remove(at: -1) == nil)
        #expect(s.pop() == "c")
    }
}

@Suite struct TabSearchReselectTests {
    // A header, three tabs, a header, one closed tab.
    let rows: [String?] = [nil, "a", "b", "c", nil, "x"]

    @Test func keepsTheSameItem() {
        #expect(TabSearch.reselect(previous: "c", at: 3, in: rows) == 3)
        // Moved up (a row above it went away).
        #expect(TabSearch.reselect(previous: "c", at: 3, in: [nil, "a", "c", nil, "x"]) == 2)
    }

    @Test func goneItemGivesItsPlaceToTheNextRow() {
        // "b" closed: "c" took row 2.
        #expect(TabSearch.reselect(previous: "b", at: 2, in: [nil, "a", "c", nil, "b2"]) == 2)
        // The last open tab closed: the next pickable row is past the header.
        #expect(TabSearch.reselect(previous: "c", at: 3, in: [nil, "a", "b", nil, "c2", "x"]) == 4)
        // Nothing after it: the last pickable row.
        #expect(TabSearch.reselect(previous: "x", at: 5, in: [nil, "a", "b", "c", nil]) == 3)
    }

    @Test func nothingHighlightedOrPickable() {
        #expect(TabSearch.reselect(previous: nil as String?, at: -1, in: rows) == nil)
        #expect(TabSearch.reselect(previous: "a", at: 1, in: [nil]) == nil)
        #expect(TabSearch.reselect(previous: "a", at: 1, in: [] as [String?]) == nil)
    }

    @Test func announcementReadsTheCounts() {
        #expect(TabSearch.announcement(open: 3, closed: 1, query: "a") == "3 open tabs, 1 recently closed")
        #expect(TabSearch.announcement(open: 1, closed: 0, query: "cafe") == "1 open tab")
        #expect(TabSearch.announcement(open: 0, closed: 2, query: "cafe") == "2 recently closed")
        #expect(TabSearch.announcement(open: 0, closed: 0, query: "zz") == "No tabs match")
        #expect(TabSearch.announcement(open: 200, closed: 0, capped: true, query: "e") == "200 or more open tabs")
        #expect(TabSearch.announcement(open: 5, closed: 1, query: "") == nil, "an empty field says nothing")
        #expect(TabSearch.announcement(open: 5, closed: 1, query: "   ") == nil, "nor does one with only spaces")
    }
}
