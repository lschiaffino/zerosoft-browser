import Foundation
import Testing
@testable import BrowserCore

@Suite struct LocalFileTests {
    @Test func opensPagesDocumentsAndPictures() {
        for name in ["a.html", "a.HTM", "a.xhtml", "saved.webarchive", "doc.pdf", "notes.txt", "pic.svg", "p.png", "p.JPG", "p.jpeg", "p.gif", "p.webp", "p.heic"] {
            #expect(LocalFile.canOpen(URL(fileURLWithPath: "/Users/me/Downloads/\(name)")), "\(name)")
        }
    }

    @Test func refusesEverythingElse() {
        #expect(!LocalFile.canOpen(nil))
        // Folders, apps, scripts, archives, files without an extension.
        #expect(!LocalFile.canOpen(URL(fileURLWithPath: "/Users/me/Downloads", isDirectory: true)))
        #expect(!LocalFile.canOpen(URL(fileURLWithPath: "/Users/me/site.html", isDirectory: true)))
        #expect(!LocalFile.canOpen(URL(fileURLWithPath: "/Applications/Calculator.app")))
        #expect(!LocalFile.canOpen(URL(fileURLWithPath: "/Users/me/run.command")))
        #expect(!LocalFile.canOpen(URL(fileURLWithPath: "/Users/me/a.zip")))
        #expect(!LocalFile.canOpen(URL(fileURLWithPath: "/Users/me/Makefile")))
        // Web addresses and other schemes are never "files".
        #expect(!LocalFile.canOpen(URL(string: "https://example.com/page.html")))
        #expect(!LocalFile.canOpen(URL(string: "data:text/html,hi")))
        // A file: URL naming another machine.
        #expect(!LocalFile.canOpen(URL(string: "file://server.example/share/a.html")))
        #expect(LocalFile.canOpen(URL(string: "file://localhost/Users/me/a.html")))
    }

    @Test func webArchivesRunNoScripts() {
        #expect(!LocalFile.allowsScripts(URL(fileURLWithPath: "/Users/me/saved.webarchive")))
        #expect(!LocalFile.allowsScripts(URL(fileURLWithPath: "/Users/me/SAVED.WEBARCHIVE")))
        #expect(LocalFile.allowsScripts(URL(fileURLWithPath: "/Users/me/page.html")))
        // Only local archives: a web address ending in .webarchive is a web page.
        #expect(LocalFile.allowsScripts(URL(string: "https://example.com/x.webarchive")))
        #expect(LocalFile.allowsScripts(nil))
    }

    @Test func readAccessIsTheFileItself() {
        let url = URL(fileURLWithPath: "/Users/me/Downloads/./sub/../page.html")
        #expect(LocalFile.readAccess(for: url).path == "/Users/me/Downloads/page.html")
    }

    @Test func fragmentJumpsStayInTheFile() {
        let page = URL(string: "file:///Users/me/docs/page.html")!
        let u = { (s: String) in URL(string: s)! }
        // A link or location.hash within the file on screen.
        #expect(LocalFile.staysInFile(u("file:///Users/me/docs/page.html#part2"), from: page, history: false))
        #expect(LocalFile.staysInFile(u("file:///Users/me/docs/page.html#"), from: page, history: false))
        #expect(LocalFile.staysInFile(u("file:///Users/me/docs/page.html#b"), from: u("file:///Users/me/docs/page.html#a"), history: false))
        // Back/Forward: the entry may have no fragment.
        #expect(LocalFile.staysInFile(page, from: u("file:///Users/me/docs/page.html#part2"), history: true))
        #expect(LocalFile.staysInFile(page, from: page, history: true))
        // A link to the file itself without a fragment loads it again.
        #expect(!LocalFile.staysInFile(page, from: page, history: false))
        #expect(!LocalFile.staysInFile(page, from: u("file:///Users/me/docs/page.html#a"), history: false))
    }

    @Test func fragmentJumpsNeverLeaveTheFile() {
        let page = URL(string: "file:///Users/me/docs/page.html")!
        let u = { (s: String) in URL(string: s)! }
        for history in [false, true] {
            #expect(!LocalFile.staysInFile(u("file:///Users/me/docs/other.html#a"), from: page, history: history))
            #expect(!LocalFile.staysInFile(u("file:///Users/me/docs/page.html?x=1#a"), from: page, history: history))
            #expect(!LocalFile.staysInFile(u("file:///Users/me/page.html#a"), from: page, history: history))
            #expect(!LocalFile.staysInFile(u("file:///Users/me/docs/sub/../../docs/secret.txt#a"), from: page, history: history))
            #expect(!LocalFile.staysInFile(u("file://evil.example/Users/me/docs/page.html#a"), from: page, history: history))
            #expect(!LocalFile.staysInFile(u("https://example.com/Users/me/docs/page.html#a"), from: page, history: history))
            #expect(!LocalFile.staysInFile(u("file:///Users/me/docs/page.html#a"), from: u("https://example.com/Users/me/docs/page.html"), history: history))
            #expect(!LocalFile.staysInFile(u("file:///Users/me/docs/#a"), from: u("file:///Users/me/docs/"), history: history))
            #expect(!LocalFile.staysInFile(u("file:///Users/me/docs/page.html#a"), from: nil, history: history))
            // Byte for byte, as WebKit decides same-document: nothing decoded or standardized.
            #expect(!LocalFile.staysInFile(u("file:///Users/me/docs/x%2F..%2Fpage.html#a"), from: page, history: history))
            #expect(!LocalFile.staysInFile(u("file:///Users/me/docs/./page.html#a"), from: page, history: history))
            #expect(!LocalFile.staysInFile(u("file:///Users/me/docs//page.html#a"), from: page, history: history))
            #expect(!LocalFile.staysInFile(u("file:///Users/me/docs/pag%65.html#a"), from: page, history: history))
            #expect(!LocalFile.staysInFile(u("file:///Users/me/docs/page.html;x#a"), from: page, history: history))
            #expect(!LocalFile.staysInFile(u("file:///Users/me/docs/Page.html#a"), from: page, history: history))
            #expect(!LocalFile.staysInFile(u("file://localhost/Users/me/docs/page.html#a"), from: page, history: history))
            #expect(!LocalFile.staysInFile(u("file:///Users/me/docs/page.html?#a"), from: page, history: history))
            #expect(!LocalFile.staysInFile(nil, from: page, history: history))
        }
    }
}
