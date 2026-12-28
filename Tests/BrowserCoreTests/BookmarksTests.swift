import Foundation
import Testing
@testable import BrowserCore

@Suite struct BookmarksTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func testAddFindAndDedupe() {
        var b = Bookmarks()
        let a = b.add(URL(string: "https://example.com/a"), title: "Example A", at: now)
        #expect(a != nil)
        #expect(b.bookmark(for: URL(string: "https://example.com/a"))?.id == a?.id)
        #expect(b.bookmark(for: URL(string: "https://example.com/b")) == nil)
        // Same page again: the existing bookmark, not a second one.
        let r14 = b.add(URL(string: "https://example.com/a"), title: "Other", at: now)
        #expect(r14?.id == a?.id)
        #expect(b.count == 1)
        #expect(b.items.first?.title == "Example A")
    }

    @Test func testOnlyWebPagesCanBeBookmarked() {
        var b = Bookmarks()
        for s in ["javascript:alert(1)", "file:///etc/passwd", "data:text/html,hi", "about:blank", "zerosoft://start", "blob:https://a.com/x"] {
            #expect(!(Bookmarks.canBookmark(URL(string: s))), "\(s)")
            let r23 = b.add(URL(string: s), title: "x", at: now)
            #expect(r23 == nil, "\(s)")
        }
        let r25 = b.add(nil, title: "x", at: now)
        #expect(r25 == nil)
        let r26 = b.add(URL(string: "https://a.com/" + String(repeating: "x", count: 3000)), title: nil, at: now)
        #expect(r26 == nil)
        #expect(b.isEmpty)
    }

    @Test func testSecretsAreStrippedAndMatchingUsesTheCleanURL() {
        var b = Bookmarks()
        let u = URL(string: "https://user:pw@app.test/callback?code=SECRET&page=2#access_token=T")
        let saved = b.add(u, title: "App", at: now)
        #expect(saved?.url == "https://app.test/callback?page=2")
        #expect(!(b.items.contains { $0.url.contains("SECRET") || $0.url.contains("pw") || $0.url.contains("access_token") }))
        // The page with the token still shows as bookmarked (star filled).
        #expect(b.bookmark(for: u)?.id == saved?.id)
    }

    @Test func testFragmentsAreKeptForSections() {
        var b = Bookmarks()
        b.add(URL(string: "https://docs.test/guide#install"), title: "Install", at: now)
        #expect(b.bookmark(for: URL(string: "https://docs.test/guide#install")) != nil)
        #expect(b.bookmark(for: URL(string: "https://docs.test/guide")) == nil)
    }

    @Test func testTitlesAreCleanedAndNeverBlank() {
        var b = Bookmarks()
        let x = b.add(URL(string: "https://evil.test/"), title: "Pay\u{202E}lapyaP\nLogin", at: now)!
        #expect(!(x.title.unicodeScalars.contains { $0.value == 0x202E || $0.value == 0x0A }))
        let long = b.add(URL(string: "https://long.test/"), title: String(repeating: "a", count: 5000), at: now)!
        #expect(long.title.count == Bookmarks.maxTitleLength)
        let blank = b.add(URL(string: "https://www.blank.test/p?q=1"), title: "   ", at: now)!
        #expect(blank.title == "blank.test/p?q=1")
        let r55 = b.rename(id: x.id, to: "Mine")
        #expect(r55)
        #expect(b.bookmark(id: x.id)?.title == "Mine")
        let r57 = b.rename(id: x.id, to: "Mine")
        #expect(!(r57), "no change, no save")
        b.rename(id: x.id, to: "")
        #expect(b.bookmark(id: x.id)?.title == "evil.test")
        let r60 = b.rename(id: UUID(), to: "x")
        #expect(!(r60))
    }

    @Test func testHostLabelIsTheRealSite() throws {
        var b = Bookmarks()
        let spoof = b.add(URL(string: "https://www.Login-Example.test:8443/paypal.com"), title: "PayPal — Log in", at: now)!
        #expect(spoof.host == "login-example.test:8443")
        // A Cyrillic "а" lookalike shows as punycode, not as the Latin name.
        let added = b.add(URL(string: "https://\u{0430}pple.com/"), title: "Apple", at: now)
        let idn = try #require(added)
        #expect(idn.host.hasPrefix("xn--"), "\(idn.host)")
    }

    @Test func testMenuTitleIsCapped() {
        let b = Bookmark(url: "https://a.test/", title: String(repeating: "b", count: 100), added: now)
        #expect(Bookmarks.menuTitle(b).count == 60)
        #expect(Bookmarks.menuTitle(b).hasSuffix("…"))
        #expect(Bookmarks.menuTitle(Bookmark(url: "https://a.test/", title: "Short", added: now)) == "Short")
    }

    @Test func testRemoveAndRestoreKeepsOrder() {
        var b = Bookmarks()
        let ids = (0..<3).compactMap { b.add(URL(string: "https://s\($0).test/"), title: "S\($0)", at: now)?.id }
        let i = b.index(of: ids[1])!
        let removed = b.remove(id: ids[1])!
        #expect(b.items.map(\.id) == [ids[0], ids[2]])
        b.restore(removed, at: i)
        #expect(b.items.map(\.id) == ids)
        b.restore(removed, at: 0)
        #expect(b.count == 3, "restoring twice doesn't duplicate")
        let r90 = b.remove(id: UUID())
        #expect(r90 == nil)
    }

    @Test func testListIsCapped() {
        var b = Bookmarks()
        for i in 0..<Bookmarks.maxCount { b.add(URL(string: "https://h.test/\(i)"), title: nil, at: now) }
        let r96 = b.add(URL(string: "https://h.test/over"), title: nil, at: now)
        #expect(r96 == nil)
        #expect(b.count == Bookmarks.maxCount)
        // An existing page still resolves when full.
        let r99 = b.add(URL(string: "https://h.test/5"), title: nil, at: now)
        #expect(r99 != nil)
    }

    @Test func testRoundTrip() throws {
        var b = Bookmarks()
        b.add(URL(string: "https://a.test/"), title: "A", at: now)
        b.add(URL(string: "https://b.test/x?y=1"), title: "B", at: now)
        let back = Bookmarks.decode(try b.encoded(), now: now)
        #expect(back == b)
    }

    @Test func testDecodeRevalidatesEditedFiles() throws {
        let id = UUID()
        let json = """
        {"version":1,"items":[
          {"id":"\(id)","url":"https://ok.test/","title":"OK","added":"2027-01-01T00:00:00Z"},
          {"id":"\(id)","url":"https://dupe-id.test/","title":"Dupe id","added":"2027-01-01T00:00:00Z"},
          {"id":"\(UUID())","url":"https://ok.test/","title":"Dupe url","added":"2027-01-01T00:00:00Z"},
          {"id":"\(UUID())","url":"javascript:alert(document.cookie)","title":"Bookmarklet","added":"2027-01-01T00:00:00Z"},
          {"id":"\(UUID())","url":"https://u:p@t.test/?token=abc","title":"T\\u202Eevil","added":"2099-01-01T00:00:00Z"}
        ]}
        """
        let b = try #require(Bookmarks.decode(Data(json.utf8), now: now))
        #expect(b.items.map(\.url) == ["https://ok.test/", "https://t.test/"])
        #expect(!(b.items[1].title.unicodeScalars.contains { $0.value == 0x202E }))
        #expect(b.items[1].added <= now, "dates from the future are clamped")
    }

    @Test func testDecodeRefusesCorruptOrUnknown() {
        #expect(Bookmarks.decode(Data("not json".utf8), now: now) == nil)
        #expect(Bookmarks.decode(Data(#"{"version":2,"items":[]}"#.utf8), now: now) == nil)
        #expect(Bookmarks.decode(Data(count: Bookmarks.maxFileBytes + 1), now: now) == nil)
    }

    @Test func testCombiningMarkTitleCantBloatTheFile() throws {
        var b = Bookmarks()
        // One Character, 200,001 scalars (a "one-letter" title of ~400 KB).
        let zalgo = "a" + String(repeating: "\u{301}", count: 200_000)
        let added = b.add(URL(string: "https://zalgo.test/"), title: zalgo, at: now)
        let x = try #require(added)
        #expect(x.title.unicodeScalars.count <= Bookmarks.maxTitleLength)
        #expect(try b.encoded().count < 2_000)
    }

    @Test func testWorstCaseFileIsReadable() throws {
        // The biggest list the writer allows must load back (never set aside).
        var b = Bookmarks()
        let path = String(repeating: "p", count: Bookmarks.maxURLLength - 40)
        let title = String(repeating: "\u{1F600}", count: 400) // 4-byte scalars, over the cap
        for i in 0..<Bookmarks.maxCount { b.add(URL(string: "https://h.test/\(i)/\(path)"), title: title, at: now) }
        #expect(b.count == Bookmarks.maxCount)
        let data = try b.encoded()
        #expect(data.count <= Bookmarks.maxFileBytes)
        #expect(Bookmarks.decode(data, now: now)?.count == Bookmarks.maxCount)
    }
}
