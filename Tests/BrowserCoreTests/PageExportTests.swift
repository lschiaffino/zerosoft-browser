import Foundation
import Testing
@testable import BrowserCore

@Suite struct PageExportTests {
    let page = URL(string: "https://shop.test/orders/42?token=secret")!

    @Test func namesComeFromTheTitle() {
        #expect(PageExport.pdfName(title: "Order #42 — Shop", url: page) == "Order #42 — Shop.pdf")
        #expect(PageExport.pdfName(title: "informe año 2026", url: page) == "informe año 2026.pdf")
        // Already a PDF name: not doubled.
        #expect(PageExport.pdfName(title: "manual.PDF", url: page) == "manual.pdf")
        // Percent signs in a title are text, not URL escapes.
        #expect(PageExport.pdfName(title: "100%25 done", url: page) == "100%25 done.pdf")
    }

    @Test func separatorsInTitlesDontCutThem() {
        #expect(PageExport.pdfName(title: "News / World / Today", url: page) == "News - World - Today.pdf")
        #expect(PageExport.pdfName(title: "a\\b", url: page) == "a-b.pdf")
        #expect(PageExport.pdfName(title: "Time 10:30", url: page) == "Time 10-30.pdf")
        // Lookalike slashes too: no name that reads like a path.
        #expect(PageExport.pdfName(title: "a\u{2215}b\u{2044}c", url: page) == "a-b-c.pdf")
        // Invisible marks (variation selector, grapheme joiner) are dropped.
        #expect(PageExport.pdfName(title: "pa\u{FE0F}y\u{034F}", url: page) == "pay.pdf")
    }

    @Test func spoofedTitlesAreDefused() {
        // Right-to-left override: would show as "Invoice ppa.pdf" for "….app".
        #expect(PageExport.pdfName(title: "Invoice \u{202E}fdp.app", url: page) == "Invoice fdp.app.pdf")
        #expect(PageExport.pdfName(title: "re\u{200B}ceipt\u{0007}", url: page) == "receipt.pdf")
        #expect(PageExport.pdfName(title: ".hidden", url: page) == "hidden.pdf")
        #expect(PageExport.pdfName(title: "a\nb", url: page) == "ab.pdf")
        #expect(PageExport.pdfName(title: "evil" + String(repeating: " ", count: 60) + ".app", url: page) == "evil .app.pdf")
        // Never the URL's query (tokens) in the name.
        #expect(!PageExport.pdfName(title: nil, url: page).contains("secret"))
    }

    @Test func fallsBackToHostThenUntitled() {
        #expect(PageExport.pdfName(title: nil, url: page) == "shop.test.pdf")
        #expect(PageExport.pdfName(title: "   ", url: page) == "shop.test.pdf")
        #expect(PageExport.pdfName(title: "\u{202E}\u{200B}", url: page) == "shop.test.pdf")
        #expect(PageExport.pdfName(title: nil, url: nil) == "Untitled.pdf")
        #expect(PageExport.pdfName(title: "...", url: URL(string: "about:blank")) == "Untitled.pdf")
        #expect(PageExport.pdfName(title: ".pdf", url: nil) == "pdf.pdf")
    }

    @Test func longTitlesAreCappedAndKeepPDF() {
        let n = PageExport.pdfName(title: String(repeating: "é", count: 300), url: page)
        #expect(n.hasSuffix(".pdf"))
        #expect(n.utf8.count <= DownloadNaming.maxNameBytes)
        let spaces = PageExport.pdfName(title: String(repeating: "a", count: 195) + " b c d e", url: page)
        #expect(spaces.utf8.count <= DownloadNaming.maxNameBytes && !spaces.contains(" .pdf"))
        // The cut lands right after a dot: no "name..pdf".
        let dots = PageExport.pdfName(title: String(repeating: "a", count: 195) + ". tail", url: page)
        #expect(dots == String(repeating: "a", count: 195) + ".pdf")
    }
}
