import Foundation
import Testing
@testable import BrowserCore

@Suite struct PageSaveTests {
    let page = URL(string: "https://shop.example/order/42")!

    private func archive(_ main: [String: Any]) -> Data {
        try! PropertyListSerialization.data(fromPropertyList: ["WebMainResource": main], format: .binary, options: 0)
    }

    @Test func onlyWebPagesCanBeSaved() {
        #expect(PageSave.canSave(page))
        #expect(PageSave.canSave(URL(string: "HTTP://example.com/")))
        #expect(!PageSave.canSave(nil))
        #expect(!PageSave.canSave(URL(string: "about:blank")))
        #expect(!PageSave.canSave(URL(string: "file:///etc/passwd")))
        #expect(!PageSave.canSave(URL(string: "data:text/html,hi")))
        #expect(!PageSave.canSave(URL(string: "blob:https://example.com/1")))
    }

    @Test func namesFollowTheFormat() {
        #expect(PageSave.suggestedName(title: "Order #42", url: page, format: .webArchive, mimeType: "text/html") == "Order #42.webarchive")
        #expect(PageSave.suggestedName(title: "Order #42", url: page, format: .pageSource, mimeType: "text/html") == "Order #42.html")
        #expect(PageSave.suggestedName(title: "notes", url: page, format: .pageSource, mimeType: "text/plain; charset=utf-8") == "notes.txt")
        // Page-controlled titles get the download sanitizer.
        #expect(PageSave.suggestedName(title: "Invoice \u{202E}fdp.app", url: page, format: .webArchive, mimeType: nil) == "Invoice fdp.app.webarchive")
        #expect(PageSave.suggestedName(title: "../../.bashrc", url: page, format: .pageSource, mimeType: "text/html").hasSuffix(".html"))
        #expect(!PageSave.suggestedName(title: "../../.bashrc", url: page, format: .pageSource, mimeType: "text/html").contains("/"))
        #expect(PageSave.suggestedName(title: nil, url: page, format: .webArchive, mimeType: nil) == "shop.example.webarchive")
        #expect(PageSave.suggestedName(title: "page.HTML", url: page, format: .pageSource, mimeType: "text/html") == "page.html")
        // Long titles are cut to leave room for the extension.
        let long = PageSave.suggestedName(title: String(repeating: "é", count: 400), url: page, format: .webArchive, mimeType: nil)
        #expect(long.hasSuffix(".webarchive") && long.utf8.count <= DownloadNaming.maxNameBytes)
    }

    @Test func pageSourceOnlyForText() {
        #expect(PageSave.sourceExtension(mimeType: "text/html") == "html")
        #expect(PageSave.sourceExtension(mimeType: "TEXT/HTML; charset=UTF-8") == "html")
        #expect(PageSave.sourceExtension(mimeType: "application/xhtml+xml") == "xhtml")
        #expect(PageSave.sourceExtension(mimeType: "text/plain") == "txt")
        #expect(PageSave.sourceExtension(mimeType: "image/png") == nil)
        #expect(PageSave.sourceExtension(mimeType: "application/pdf") == nil)
        #expect(PageSave.sourceExtension(mimeType: nil) == nil)
        #expect(PageSave.fileExtension(.pageSource, mimeType: "image/png") == nil)
        #expect(PageSave.fileExtension(.webArchive, mimeType: "image/png") == "webarchive")
    }

    @Test func renamingSwapsOnlyTheExtension() {
        #expect(PageSave.renamed("Order.webarchive", from: "webarchive", to: "html") == "Order.html")
        #expect(PageSave.renamed("My edit.WEBARCHIVE", from: "webarchive", to: "html") == "My edit.html")
        #expect(PageSave.renamed("typed without", from: "webarchive", to: "html") == "typed without.html")
        #expect(PageSave.renamed(".webarchive", from: "webarchive", to: "html") == "Untitled.html")
        #expect(PageSave.renamed("a.html", from: "html", to: "webarchive") == "a.webarchive")
    }

    @Test func readsTheMainResource() {
        let html = Data("<p>hi</p>".utf8)
        let a = archive(["WebResourceData": html, "WebResourceMIMEType": "text/html",
                         "WebResourceTextEncodingName": "UTF-8", "WebResourceURL": "https://shop.example/"])
        let main = PageSave.mainResource(ofArchive: a)
        #expect(main == .init(data: html, mimeType: "text/html", textEncoding: "UTF-8", url: "https://shop.example/"))
    }

    @Test func malformedArchivesGiveNothing() {
        #expect(PageSave.mainResource(ofArchive: Data()) == nil)
        #expect(PageSave.mainResource(ofArchive: Data("<html>not a plist</html>".utf8)) == nil)
        #expect(PageSave.mainResource(ofArchive: archive(["WebResourceMIMEType": "text/html"])) == nil)
        #expect(PageSave.mainResource(ofArchive: archive(["WebResourceData": "a string, not data"])) == nil)
        let notDict = try! PropertyListSerialization.data(fromPropertyList: ["a", "b"], format: .binary, options: 0)
        #expect(PageSave.mainResource(ofArchive: notDict) == nil)
        // Missing optional fields are fine; the wrong type reads as missing.
        let bare = PageSave.mainResource(ofArchive: archive(["WebResourceData": Data("x".utf8), "WebResourceMIMEType": 7]))
        #expect(bare?.data == Data("x".utf8) && bare?.mimeType == nil)
    }

    @Test func pdfNamesUnchanged() {
        #expect(PageExport.pdfName(title: "manual.PDF", url: page) == "manual.pdf")
        #expect(PageExport.fileName(title: "a.pdf", url: page, ext: "pdf") == "a.pdf")
    }
}
