import Foundation
import Testing
@testable import BrowserCore

@Suite struct TabPinningTests {
    let p: [Bool] = [true, true, false, false, false]  // two pinned, three not

    @Test func pinnedBlockIsAtTheFront() {
        #expect(TabPinning.pinnedCount(p) == 2)
        #expect(TabPinning.pinnedCount([]) == 0)
        #expect(TabPinning.pinnedCount([false, true]) == 0, "only a leading run counts")
    }

    @Test func newTabsNeverLandInsideThePinnedBlock() {
        #expect(TabPinning.insertionIndex(requested: nil, isPinned: false, pinned: p) == 5)
        #expect(TabPinning.insertionIndex(requested: 1, isPinned: false, pinned: p) == 2, "a popup of a pinned tab goes after the block")
        #expect(TabPinning.insertionIndex(requested: 3, isPinned: false, pinned: p) == 3)
        #expect(TabPinning.insertionIndex(requested: 99, isPinned: false, pinned: p) == 5)
        #expect(TabPinning.insertionIndex(requested: -4, isPinned: false, pinned: p) == 2)
        // A pinned tab (session restore, ⌘⇧T) stays inside the block.
        #expect(TabPinning.insertionIndex(requested: nil, isPinned: true, pinned: p) == 2)
        #expect(TabPinning.insertionIndex(requested: 0, isPinned: true, pinned: p) == 0)
        #expect(TabPinning.insertionIndex(requested: 4, isPinned: true, pinned: p) == 2)
        #expect(TabPinning.insertionIndex(requested: nil, isPinned: true, pinned: []) == 0)
    }

    @Test func pinningMovesToTheEndOfTheBlockUnpinningToTheStartOfTheRest() {
        // Pin the last tab: after the two pinned ones.
        #expect(TabPinning.destination(togglingPinOf: 4, pinned: p) == 2)
        // Pin the first unpinned one: it stays where it is.
        #expect(TabPinning.destination(togglingPinOf: 2, pinned: p) == 2)
        // Unpin the first pinned tab: right after the remaining pinned one.
        #expect(TabPinning.destination(togglingPinOf: 0, pinned: p) == 1)
        #expect(TabPinning.destination(togglingPinOf: 1, pinned: p) == 1)
        #expect(TabPinning.destination(togglingPinOf: 0, pinned: [false]) == 0)
    }

    @Test func closingOthersOrToTheRightKeepsPinnedTabs() {
        #expect(TabPinning.others(keeping: 3, pinned: p) == [4, 2])
        #expect(TabPinning.others(keeping: 0, pinned: p) == [4, 3, 2])
        #expect(TabPinning.toTheRight(of: 0, pinned: p) == [4, 3, 2])
        #expect(TabPinning.toTheRight(of: 4, pinned: p) == [])
        #expect(TabPinning.others(keeping: 0, pinned: [true, true]) == [])
    }

    @Test func aClickedLinkToAnotherSiteLeavesThePinnedTab() {
        let mail = URL(string: "https://mail.example.com/inbox")
        func opens(_ target: String, pinned: Bool = true, click: Bool = true, method: String? = "GET", main: Bool = true,
                   from: URL? = mail) -> Bool {
            TabPinning.linkOpensNewTab(isPinned: pinned, userClick: click, method: method, fromMainFrame: main,
                                       current: from, target: URL(string: target))
        }
        #expect(opens("https://news.example.org/a"))
        #expect(opens("https://example.com/"), "another host counts, even on the same domain")
        #expect(!opens("https://mail.example.com/msg/1"), "same host stays in the tab")
        #expect(!opens("http://MAIL.example.com./x"), "case, trailing dot and scheme don't make it another host")
        #expect(!opens("https://www.mail.example.com/"), "www. is ignored")
        #expect(!opens("https://news.example.org/", pinned: false), "only pinned tabs")
        #expect(!opens("https://news.example.org/", click: false), "a script's navigation stays in the tab")
        #expect(!opens("https://news.example.org/", method: "POST"), "a form post stays in the tab")
        #expect(!opens("https://news.example.org/", main: false), "a frame's link stays")
        #expect(!opens("mailto:a@example.org"), "only web pages")
        #expect(!opens("https://news.example.org/", from: nil), "a pinned start page follows its links")
        #expect(!opens("https://mail.example.com:8443/x"), "another port of the same host stays")    }

    @Test func compactLabel() {
        #expect(TabPinning.label(title: "mail — Inbox", host: "mail.example.com") == "M")
        #expect(TabPinning.label(title: "  «42» news", host: nil) == "4")
        #expect(TabPinning.label(title: "—", host: "www.wikipedia.org") == "W")
        #expect(TabPinning.label(title: nil, host: nil) == "•")
    }

    @Test func sessionKeepsPinnedTabsFirstAndTheSelectedTab() throws {
        let w = SessionSnapshot.window(tabs: [
            (URL(string: "https://a.example/"), "A", true),
            (URL(string: "https://b.example/"), "B", false),
        ], selected: 1)
        #expect(w.tabs.map(\.pinned) == [true, nil], "only pinned tabs carry the key")
        let json = String(decoding: try SessionSnapshot(windows: [w]).encoded(), as: UTF8.self)
        #expect(json.components(separatedBy: "pinned").count == 2)

        // An edited file with a pinned tab after others: pinned comes first,
        // the selection follows its tab.
        let edited = SessionSnapshot(windows: [SessionSnapshot.Window(tabs: [
            .init(url: "https://b.example/", title: "B"),
            .init(url: "file:///etc/passwd", title: "dropped"),
            .init(url: "https://c.example/", title: "C", pinned: true),
            .init(url: "https://d.example/", title: "D"),
        ], selected: 3)])
        let back = try #require(SessionSnapshot.decode(try edited.encoded()))
        #expect(back.windows[0].tabs.map(\.title) == ["C", "B", "D"])
        #expect(back.windows[0].selected == 2, "D stays selected")
        // The pinned tab selected, last in the file: it comes first and stays selected.
        var e3 = edited
        e3.windows[0].selected = 2
        #expect(SessionSnapshot.decode(try e3.encoded())?.windows[0].selected == 0, "C")
        // A pinned key that isn't a Bool doesn't lose the session.
        let odd = #"{"version":1,"windows":[{"selected":0,"tabs":[{"url":"https://a.example/","pinned":"yes"},{"url":"https://b.example/","pinned":true}]}]}"#
        let oddBack = try #require(SessionSnapshot.decode(Data(odd.utf8)))
        #expect(oddBack.windows[0].tabs.map(\.url) == ["https://b.example/", "https://a.example/"])
        #expect(oddBack.windows[0].selected == 1, "a.example stays selected")
        // Selected tab dropped: the nearest kept one before it.
        var e2 = edited
        e2.windows[0].selected = 1
        #expect(SessionSnapshot.decode(try e2.encoded())?.windows[0].selected == 1, "B")
    }
}
