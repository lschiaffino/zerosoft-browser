import Foundation
import Testing
@testable import BrowserCore

@Suite struct DroppedItemTests {
    let page = URL(fileURLWithPath: "/Users/me/Downloads/saved.html")

    @Test func acceptsOpenableFilesAndWebLinks() {
        let urls = [page, URL(fileURLWithPath: "/Users/me/a.zip"), URL(fileURLWithPath: "/Users/me/Desktop", isDirectory: true),
                    URL(string: "https://example.com/a")!, URL(string: "http://example.com")!,
                    URL(string: "javascript:alert(1)")!, URL(string: "data:text/html,hi")!, URL(string: "ftp://example.com/x")!,
                    URL(string: "file://server.example/share/a.html")!, URL(string: "https:///nohost")!]
        #expect(DroppedItem.accepted(urls, fromPage: false) == [page, URL(string: "https://example.com/a")!, URL(string: "http://example.com")!])
    }

    @Test func aDragFromAPageOpensNothing() {
        #expect(DroppedItem.accepted([page, URL(string: "https://example.com/")!], fromPage: true).isEmpty)
    }

    private func match(_ url: URL, _ dropped: [URL], method: String? = "GET", isOther: Bool = true, now: TimeInterval = 100.5) -> URL? {
        DroppedItem.match(url, method: method, isOther: isOther, dropped: dropped, droppedAt: 100, now: now)
    }

    @Test func webKitsLoadOfTheDroppedItemMatches() {
        let web = URL(string: "https://Example.com")!
        // The item dropped is what opens, not the load's spelling of it.
        #expect(match(URL(string: "https://example.com/")!, [web]) == web)
        #expect(match(URL(fileURLWithPath: "/Users/me/Downloads/../Downloads/saved.html"), [page]) == page)
        #expect(match(page, [URL(string: "https://example.com/")!, page]) == page)
        #expect(match(page, [page], method: nil) == page)
    }

    @Test func anythingElseDoesNot() {
        let web = URL(string: "https://example.com/a")!
        // Another address, another file, another fragment.
        #expect(match(URL(string: "https://example.org/a")!, [web]) == nil)
        #expect(match(URL(string: "https://example.com/b")!, [web]) == nil)
        #expect(match(URL(string: "https://example.com/a#x")!, [web]) == nil)
        #expect(match(URL(fileURLWithPath: "/Users/me/Downloads/secret.html"), [page]) == nil)
        // A form POST, a link click or reload (not WebKit's drop load).
        #expect(match(web, [web], method: "POST") == nil)
        #expect(match(web, [web], isOther: false) == nil)
        // Too late, or a clock going back.
        #expect(match(page, [page], now: 100 + DroppedItem.window + 0.1) == nil)
        #expect(match(page, [page], now: 99) == nil)
        #expect(match(page, []) == nil)
        // A web address never matches a file.
        #expect(match(URL(string: "https://example.com/Users/me/Downloads/saved.html")!, [page]) == nil)
    }

    @Test func severalFilesOpenEachBehindTheFirst() {
        let f = { (n: String) in URL(fileURLWithPath: "/Users/me/Downloads/\(n)") }
        let web = URL(string: "https://example.com/a")!
        let drop = [f("a.pdf"), f("b.png"), web, f("c.zip"), f("d.txt"), f("./b.png")]
        // In the order dropped, without the one that opened, repeats, links or kinds Open File… refuses.
        #expect(DroppedItem.moreFiles(drop, opened: f("a.pdf"), fromPage: false) == [f("b.png"), f("d.txt")])
        // The item that opened may be any of them (WebKit's load, the tab bar's first).
        #expect(DroppedItem.moreFiles(drop, opened: f("b.png"), fromPage: false) == [f("a.pdf"), f("d.txt")])
        #expect(DroppedItem.moreFiles(drop, opened: web, fromPage: false) == [f("a.pdf"), f("b.png"), f("d.txt")])
        #expect(DroppedItem.moreFiles([f("a.pdf")], opened: f("a.pdf"), fromPage: false).isEmpty)
        // A page's drag opens no more files.
        #expect(DroppedItem.moreFiles(drop, opened: web, fromPage: true).isEmpty)
    }

    @Test func aDropOpensAtMostMaxFiles() {
        let files = (0..<50).map { URL(fileURLWithPath: "/Users/me/p\($0).pdf") }
        let more = DroppedItem.moreFiles(files, opened: files[0], fromPage: false)
        #expect(more.count == DroppedItem.maxFiles - 1)
        #expect(more == Array(files[1..<DroppedItem.maxFiles]))
    }

    @Test func theTabBarOpensTheFirstItemAndPageLinksButNotPageFiles() {
        let web = URL(string: "https://example.com/a")!
        #expect(DroppedItem.tabBarItem([URL(string: "javascript:x")!, page, web], fromPage: false) == page)
        // Dragged from a page: its links open in a new tab, its file: links don't.
        #expect(DroppedItem.tabBarItem([page, web], fromPage: true) == web)
        #expect(DroppedItem.tabBarItem([page], fromPage: true) == nil)
        #expect(DroppedItem.tabBarItem([URL(fileURLWithPath: "/Users/me/a.zip")], fromPage: false) == nil)
        #expect(DroppedItem.tabBarItem([], fromPage: false) == nil)
    }

    @Test func whereItOpens() {
        #expect(DroppedItem.opensInNewTab(pageKeepsState: true))
        #expect(!DroppedItem.opensInNewTab(pageKeepsState: false))
        #expect(DroppedItem.opensInNewTab(pageKeepsState: nil))
        #expect(DroppedItem.opensInNewTab(pageKeepsState: false, isPinned: true))
        #expect(DroppedItem.opensInNewTab(pageKeepsState: false, underSheet: true))
    }
}
