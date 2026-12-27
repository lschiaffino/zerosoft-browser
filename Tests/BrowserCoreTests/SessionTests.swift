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
    }
}
