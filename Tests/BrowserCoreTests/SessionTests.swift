import Foundation
import Testing
@testable import BrowserCore

@Suite struct SessionSnapshotTests {
    @Test func onlyWebURLsArePersistedAndCredentialsAreStripped() {
        #expect(SessionSnapshot.persistableURL(URL(string: "https://example.com/a?b=1#c")) == "https://example.com/a?b=1#c")
        #expect(SessionSnapshot.persistableURL(URL(string: "http://example.com/")) == "http://example.com/")
        #expect(SessionSnapshot.persistableURL(URL(string: "https://bob:hunter2@example.com/x")) == "https://example.com/x")
        #expect(SessionSnapshot.persistableURL(URL(string: "HTTPS://Example.com/")) != nil)
        for bad in ["about:blank", "file:///etc/passwd", "data:text/html,hi", "javascript:alert(1)",
                    "blob:https://example.com/123", "ftp://example.com/", "https:///nohost"] {
            #expect(SessionSnapshot.persistableURL(URL(string: bad)) == nil, "\(bad)")
        }
        #expect(SessionSnapshot.persistableURL(nil) == nil)
        let huge = URL(string: "https://example.com/?q=" + String(repeating: "a", count: 9000))
        #expect(SessionSnapshot.persistableURL(huge) == nil)
    }

    @Test func secretsInQueryAndFragmentAreNotPersisted() {
        let p = { (s: String) in SessionSnapshot.persistableURL(URL(string: s)) }
        #expect(p("https://app.test/cb?code=abc&state=xyz") == "https://app.test/cb?state=xyz")
        #expect(p("https://app.test/cb?Code=abc") == "https://app.test/cb")
        #expect(p("https://app.test/reset?token=s3cret&lang=es") == "https://app.test/reset?lang=es")
        #expect(p("https://app.test/#access_token=abc&token_type=bearer") == "https://app.test/")
        #expect(p("https://app.test/#/callback?id_token=abc") == "https://app.test/")
        // Ordinary queries and SPA fragments survive.
        #expect(p("https://duckduckgo.com/?q=swift+code") == "https://duckduckgo.com/?q=swift+code")
        #expect(p("https://mail.test/#inbox/123") == "https://mail.test/#inbox/123")
        #expect(p("https://docs.test/page#section-2") == "https://docs.test/page#section-2")
    }

    @Test func windowDropsUnpersistableTabsAndKeepsSelection() {
        let tabs: [(url: URL?, title: String?)] = [
            (URL(string: "https://a.test/"), "A"),
            (nil, "New Tab"),                          // start page
            (URL(string: "https://c.test/"), "C"),
            (URL(string: "file:///tmp/x.html"), "X"),
        ]
        #expect(SessionSnapshot.window(tabs: tabs, selected: 2) ==
                .init(tabs: [.init(url: "https://a.test/", title: "A"), .init(url: "https://c.test/", title: "C")], selected: 1))
        // Selected tab dropped: nearest kept tab before it.
        #expect(SessionSnapshot.window(tabs: tabs, selected: 1).selected == 0)
        #expect(SessionSnapshot.window(tabs: tabs, selected: 3).selected == 1)
        // Only unpersistable tabs: empty window.
        #expect(SessionSnapshot.window(tabs: [(nil, nil)], selected: 0).tabs.isEmpty)
    }

    @Test func titlesAreCappedAndEmptyTitlesDropped() {
        let w = SessionSnapshot.window(tabs: [(URL(string: "https://a.test/"), String(repeating: "t", count: 1000)),
                                              (URL(string: "https://b.test/"), "")], selected: 0)
        #expect(w.tabs[0].title?.count == SessionSnapshot.maxTitleLength)
        #expect(w.tabs[1].title == nil)
    }

    @Test func titlesAreWrittenCleaned() {
        let u = URL(string: "https://a.test/")
        let w = SessionSnapshot.window(tabs: [
            (u, "Invoice\u{202E}fdp.app"),                 // bidi override: would read "Invoice ppa.pdf"
            (u, "Pay\u{200B}Pal\nLogin\u{2028}now"),        // zero-width space, line breaks
            (u, "\u{200B}\u{2060}\u{FEFF}"),                 // only invisible characters
            (u, "e" + String(repeating: "\u{301}", count: 50)), // Zalgo stack
        ], selected: 0)
        #expect(w.tabs.map(\.title) == ["Invoice fdp.app", "PayPal Login now", nil, "e" + String(repeating: "\u{301}", count: PageTitle.maxMarksPerLetter)])
    }

    @Test func decodeCleansTitlesOfAnEditedFile() throws {
        let raw = SessionSnapshot(windows: [.init(tabs: [
            .init(url: "https://a.test/", title: "Invoice\u{202E}fdp.app"),
            .init(url: "https://b.test/", title: "\u{200B}"),
            .init(url: "https://c.test/", title: String(repeating: "\n", count: 100_000) + "Hidden"),
            .init(url: "https://d.test/", title: String(repeating: "x", count: 1_000_000)),
        ], selected: 0)])
        // Encoded as is (as an older version or a hand edit would leave it).
        let s = SessionSnapshot.decode(try raw.encoded())
        let titles = try #require(s?.windows.first?.tabs.map(\.title))
        try #require(titles.count == 4, "every tab kept")
        #expect(titles[0] == "Invoice fdp.app")
        #expect(titles[1] == nil)
        #expect(titles[2] == nil, "a title past the scan limit is not dug out of 100k line breaks")
        #expect(titles[3]?.count == SessionSnapshot.maxTitleLength)
    }

    @Test func roundTrip() throws {
        let s = SessionSnapshot(windows: [
            .init(tabs: [.init(url: "https://a.test/", title: "A"), .init(url: "https://b.test/", title: nil)], selected: 1),
            .init(tabs: [.init(url: "https://c.test/", title: "C")], selected: 0),
        ])
        #expect(SessionSnapshot.decode(try s.encoded()) == s)
    }

    @Test func corruptOrUnknownFilesAreIgnored() {
        #expect(SessionSnapshot.decode(Data("not json".utf8)) == nil)
        #expect(SessionSnapshot.decode(Data()) == nil)
        #expect(SessionSnapshot.decode(Data(#"{"version":99,"windows":[]}"#.utf8)) == nil)
        #expect(SessionSnapshot.decode(Data(#"{"version":1}"#.utf8)) == nil)
    }

    @Test func decodeRevalidatesAnEditedFile() {
        // Someone edits session.json to inject local or script URLs.
        let json = #"""
        {"version":1,"windows":[
          {"tabs":[{"url":"file:///etc/passwd"},{"url":"javascript:alert(1)"},{"url":"https://u:p@ok.test/"}],"selected":7},
          {"tabs":[{"url":"about:blank"}],"selected":0}
        ]}
        """#
        let s = SessionSnapshot.decode(Data(json.utf8))
        #expect(s == SessionSnapshot(windows: [.init(tabs: [.init(url: "https://ok.test/", title: nil)], selected: 0)]))
    }

    @Test func decodeCapsWindowsAndTabs() throws {
        let tab = SessionSnapshot.TabEntry(url: "https://a.test/", title: nil)
        let big = SessionSnapshot(windows: Array(repeating: .init(tabs: Array(repeating: tab, count: 600), selected: 0), count: 60))
        let s = try #require(SessionSnapshot.decode(try big.encoded()))
        #expect(s.windows.count == SessionSnapshot.maxWindows)
        #expect(s.windows[0].tabs.count == SessionSnapshot.maxTabsPerWindow)
    }
}

@Suite struct SessionFileTests {
    private func tempFile() -> SessionFile {
        SessionFile(url: FileManager.default.temporaryDirectory
            .appendingPathComponent("zs-session-test-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("session.json"))
    }

    @Test func savesAtomicallyWithOwnerOnlyPermissions() throws {
        let f = tempFile()
        defer { try? FileManager.default.removeItem(at: f.url.deletingLastPathComponent()) }
        #expect(f.load() == nil)
        let s1 = SessionSnapshot(windows: [.init(tabs: [.init(url: "https://a.test/", title: "A")], selected: 0)])
        try f.save(s1)
        #expect(f.load() == s1)
        let s2 = SessionSnapshot(windows: [.init(tabs: [.init(url: "https://b.test/", title: nil)], selected: 0)])
        try f.save(s2) // replaces
        #expect(f.load() == s2)
        let perms = try FileManager.default.attributesOfItem(atPath: f.url.path)[.posixPermissions] as? Int
        #expect(perms == 0o600)
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: f.url.deletingLastPathComponent().path)
        #expect(leftovers == ["session.json"])
        f.delete()
        #expect(f.load() == nil)
        #expect(f.read() == .missing)
    }

    @Test func unusableFilesAreReportedAndSetAsideNotDeleted() throws {
        let f = tempFile()
        let dir = f.url.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let newer = Data(#"{"version":2,"windows":[]}"#.utf8) // written by a newer build
        try newer.write(to: f.url)
        #expect(f.read() == .unusable)
        f.setAside()
        #expect(f.read() == .missing)
        #expect(try Data(contentsOf: dir.appendingPathComponent("session.bad.json")) == newer)
    }

    @Test func oversizedFilesAreNotParsed() throws {
        let f = tempFile()
        let dir = f.url.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(count: SessionSnapshot.maxFileBytes + 1).write(to: f.url)
        #expect(f.read() == .unusable)
    }
}
