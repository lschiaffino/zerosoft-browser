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
}
