import AppKit
import BrowserCore
import PDFKit
import WebKit

/// `ZeroBrowser --print-dir DIR --print-test out.png http://127.0.0.1:PORT/index.html`
/// (serve Tests/PrintPages). Checks File ▸ Print… (⌘P) and Export as PDF…:
/// the menu items, the safe suggested name for a title with a bidi override,
/// a paginated PDF written through the same path as Export as PDF… (the
/// page's print style applies, no header/footer with the address), and both
/// items greyed out on a crashed tab or under a sheet. Writes a PNG of the
/// window, of the PDF's first page and of the print sheet. Prints PASS/FAIL
/// per check, exits 0 only if all pass.
final class PrintTest {
    let controller: BrowserWindowController
    let output: URL
    let page: URL
    let dir: URL
    private var failures = 0

    init(controller: BrowserWindowController, output: URL, page: URL, dir: URL) {
        self.controller = controller
        self.output = output
        self.page = TestPages.fresh(page)
        self.dir = dir
    }

    private func check(_ ok: Bool, _ name: String) {
        print("print-test: \(ok ? "PASS" : "FAIL") \(name)")
        if !ok { failures += 1 }
    }

    private var fileMenu: NSMenu? { NSApp.mainMenu?.items.first { $0.submenu?.title == "File" }?.submenu }
    private func item(_ title: String) -> NSMenuItem? { fileMenu?.items.first { $0.title == title } }
    private func enabled(_ title: String) -> Bool { item(title).map { controller.validateMenuItem($0) } ?? false }

    func run() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 100) { [weak self] in
            print("print-test: FAIL timed out"); self?.failures += 1; self?.finish()
        }
        let p = item("Print…")
        check(p?.keyEquivalent == "p" && p?.keyEquivalentModifierMask == .command, "File ▸ Print… is ⌘P")
        check(item("Export as PDF…") != nil, "File ▸ Export as PDF… exists")
        check(enabled("Print…") && enabled("Export as PDF…"), "both enabled on the start page")
        controller.onFinishLoad = { [weak self] _ in
            self?.controller.onFinishLoad = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self?.export() }
        }
        controller.open(page, typed: true)
    }

    private func export() {
        guard controller.current?.liveWebView != nil, let tab = controller.current else { check(false, "page loaded"); return finish() }
        let name = controller.suggestedPDFName
        check(name == "Invoice fdp.app.pdf", "suggested name drops the bidi override (got \(name.debugDescription))")
        check(controller.printJobTitle == "Invoice fdp.app", "print job titled with the same safe name")
        check(enabled("Print…") && enabled("Export as PDF…"), "both enabled on a loaded page")
        // The tab strip and the window title (Window menu, Mission Control) get the same cleaning.
        let tabTitle = controller.tabButtonsForTest.first { $0.state == .on }?.title
        check(tabTitle == "Invoice fdp.app", "the tab shows the title without the bidi override (got \(tabTitle.debugDescription))")
        check(controller.window?.title == "Invoice fdp.app", "so does the window title (got \(controller.window?.title.debugDescription ?? "nil"))")
        // The real menu action: a save sheet suggesting that name.
        controller.exportPDF(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [self] in
            let panel = controller.window?.attachedSheet as? NSSavePanel
            check(panel != nil, "Export as PDF… shows a save sheet")
            check(panel?.nameFieldStringValue == name, "the save sheet suggests \(name) (got \(panel?.nameFieldStringValue ?? "nil"))")
            if let panel { controller.window?.endSheet(panel, returnCode: .cancel) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in write(tab, name) }
        }
    }

    /// The step after the save sheet's OK, with the chosen file.
    private func write(_ tab: Tab, _ name: String) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let pdfURL = dir.appendingPathComponent(name)
        // An older file there: replaced only by a complete export.
        try? Data("old".utf8).write(to: pdfURL)
        controller.finishExport(of: .init(tab), to: pdfURL, progress: false) { [self] ok in
            check(ok, "Export as PDF reports success")
            let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? ["?"]
            let leftovers = names.filter { $0.hasPrefix(".zerosoft-export-") }
            check(leftovers.isEmpty, "no temporary file left next to it (\(leftovers))")
            inspect(pdfURL)
            backgrounds(tab)
        }
    }

    /// Pixels of the page's red background band on a PDF page.
    private func redPixels(_ page: PDFPage) -> Int {
        let size = page.bounds(for: .mediaBox).size
        let img = page.thumbnail(of: NSSize(width: size.width / 2, height: size.height / 2), for: .mediaBox)
        guard let tiff = img.tiffRepresentation, let bmp = NSBitmapImageRep(data: tiff) else { return -1 }
        var n = 0
        for x in stride(from: 0, to: bmp.pixelsWide, by: 2) {
            for y in stride(from: 0, to: bmp.pixelsHigh, by: 2) {
                guard let c = bmp.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                if c.redComponent > 0.8 && c.greenComponent < 0.3 && c.blueComponent < 0.3 { n += 1 }
            }
        }
        return n
    }

    /// Sets the Settings ▸ General checkbox by clicking the real one (only
    /// when it isn't already in that state). Returns the saved value.
    @discardableResult
    private func setPrintBackgrounds(_ on: Bool) -> Bool {
        let g = SettingsWindowController.shared.general
        _ = g.view
        g.refresh()
        if (g.printBackgrounds.state == .on) != on { g.printBackgrounds.performClick(nil) }
        return BrowserSettings.printBackgrounds(in: AppSettings.defaults)
    }

    /// Settings ▸ General ▸ "Print backgrounds" on: the same export now
    /// carries the red band; off again, it doesn't.
    private func backgrounds(_ tab: Tab) {
        check(setPrintBackgrounds(true), "ticking Settings ▸ General ▸ Print backgrounds is remembered")
        let url = dir.appendingPathComponent("backgrounds.pdf")
        guard let wv = tab.liveWebView else { check(false, "page still live"); return changed(tab) }
        controller.writePDF(of: wv, to: url, progress: false) { [self] ok in
            let doc = PDFDocument(url: url)
            let red = doc?.page(at: 0).map(redPixels) ?? -1
            check(ok && red > 100, "with Print backgrounds on, the page's background colour is printed (\(red) red samples)")
            check(!setPrintBackgrounds(false), "unticking it turns it off again")
            let again = dir.appendingPathComponent("backgrounds-off.pdf")
            controller.writePDF(of: wv, to: again, progress: false) { [self] ok in
                let doc = PDFDocument(url: again)
                let red = doc?.page(at: 0).map(redPixels) ?? -1
                check(ok && red == 0, "turned off, the next export has no background colour (\(red) red samples)")
                changed(tab)
            }
        }
    }

    /// The page navigates while the save sheet is open: nothing is written.
    private func changed(_ tab: Tab) {
        let asked = BrowserWindowController.ExportedPage(tab)
        let other = dir.appendingPathComponent("changed.pdf")
        controller.onFinishLoad = { [self] _ in
            controller.onFinishLoad = nil
            controller.finishExport(of: asked, to: other, progress: false) { [self] ok in
                check(!ok && !FileManager.default.fileExists(atPath: other.path), "a page that changed meanwhile is not exported")
                let alert = controller.window?.attachedSheet
                check(alert != nil, "and an alert says so")
                if let alert { controller.window?.endSheet(alert) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in crashed() }
            }
        }
        var c = URLComponents(url: page, resolvingAgainstBaseURL: false)!
        c.queryItems = (c.queryItems ?? []) + [URLQueryItem(name: "next", value: "1")]
        controller.open(c.url!, typed: true)
    }

    private func inspect(_ url: URL) {
        guard let doc = PDFDocument(url: url) else { check(false, "a PDF was written at \(url.lastPathComponent)"); return }
        let text = doc.string ?? ""
        print("print-test: info \(doc.pageCount) pages, \(text.count) characters")
        check(doc.pageCount >= 2, "paginated: \(doc.pageCount) pages")
        check(text.contains("PRINTMARKER-7Q4") && text.contains("PRINTEND-3K8"), "the PDF holds the page's text, first to last line")
        check(!text.contains("SCREENONLY-9Z2"), "the page's @media print style applied (screen-only box left out)")
        let run = URLComponents(url: page, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "run" }?.value ?? "?"
        check(!text.contains(run) && !text.contains("127.0.0.1"), "the page's address is not printed")
        // AppKit's header is the title and date, its footer "Page 1 of N".
        check(!text.contains("Invoice") && !text.contains("Page 1") && !text.contains("1 of \(doc.pageCount)"),
              "no header or footer (no title, no page numbers)")
        let meta = doc.documentAttributes ?? [:]
        let metaText = meta.values.map { "\($0)" }.joined(separator: " ")
        check(!metaText.contains("127.0.0.1") && !metaText.contains("\u{202E}"), "PDF metadata has no address and no bidi override")
        print("print-test: info PDF metadata \(metaText.debugDescription)")
        if let first = doc.page(at: 0) {
            let red = redPixels(first)
            check(red == 0, "Print backgrounds is off by default: no background colour printed (\(red) red samples)")
            let size = first.bounds(for: .mediaBox).size
            let paper = NSPrintInfo.shared.paperSize
            check(abs(size.width - paper.width) < 1 && abs(size.height - paper.height) < 1,
                  "pages are the paper size (\(Int(size.width))×\(Int(size.height)))")
            // Proof for the run folder: the first page as an image.
            let img = first.thumbnail(of: NSSize(width: size.width * 1.5, height: size.height * 1.5), for: .mediaBox)
            let png = output.deletingPathExtension().path + "-pdf-page1.png"
            if let tiff = img.tiffRepresentation, let bmp = NSBitmapImageRep(data: tiff),
               let data = bmp.representation(using: .png, properties: [:]) {
                try? data.write(to: URL(fileURLWithPath: png)); print("print-test: wrote \(png)")
            }
        }
    }

    /// A crashed tab shows our panel, not the page: nothing to print.
    private func crashed() {
        guard let tab = controller.current else { return finish() }
        tab.crashNotice = .stopped
        check(!enabled("Print…") && !enabled("Export as PDF…"), "both greyed out on a crashed tab")
        tab.crashNotice = nil
        check(enabled("Print…"), "enabled again once the page is back")
        SelfTest.writeWindowPNG(of: controller, to: output) { [self] error in
            if let error { print("print-test: screenshot failed \(error)") } else { print("print-test: wrote \(output.path)") }
            blankTitle()
        }
    }

    /// A title of only invisible characters (zero-width, Hangul filler, line
    /// breaks) would make a blank tab: the host shows instead.
    private func blankTitle() {
        controller.current?.liveWebView?.evaluateJavaScript("document.title = '\\u200B\\u3164\\n\\u202E'; 0") { [self] _, _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in
                let tabTitle = controller.tabButtonsForTest.first { $0.state == .on }?.title
                check(controller.current?.liveWebView?.title?.isEmpty == false, "the page set an invisible title")
                check(tabTitle == "127.0.0.1" && controller.window?.title == "127.0.0.1",
                      "an invisible title shows the host (tab \(tabTitle.debugDescription), window \(controller.window?.title.debugDescription ?? "nil"))")
                sheet()
            }
        }
    }

    /// ⌘P opens the print sheet on the window; while it's up, both items grey out.
    private func sheet() {
        // The setting is read when the sheet opens: on now, the page prints backgrounds.
        setPrintBackgrounds(true)
        controller.printPage(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [self] in
            // (NSPrintOperation.current is only set inside the operation's own run.)
            let s = controller.window?.attachedSheet
            print("print-test: info sheet \(s.map { String(describing: type(of: $0)) } ?? "none")")
            check(s != nil && !(s is NSSavePanel) && s?.contentView?.subviews.isEmpty == false, "Print… shows the print sheet on the window")
            check(!enabled("Print…") && !enabled("Export as PDF…"), "both greyed out while a sheet is up")
            check(controller.current?.liveWebView?.configuration.preferences.shouldPrintBackgrounds == true,
                  "opening the sheet set the page's print-backgrounds preference from Settings (the exports above prove what it prints)")
            let shot = URL(fileURLWithPath: output.deletingPathExtension().path + "-sheet.png")
            SelfTest.writeWindowPNG(of: controller, to: shot) { [self] error in
                if error == nil { print("print-test: wrote \(shot.path)") }
                setPrintBackgrounds(false)
                if let sheet = controller.window?.attachedSheet { controller.window?.endSheet(sheet, returnCode: .cancel) }
                after(1.0) { [self] in pagePrint() }
            }
        }
    }

    // MARK: window.print() from the page

    /// The page calls print() (from a timer, so evaluateJavaScript isn't the
    /// one waiting); `returned` counts calls that came back.
    private func pagePrintCall() {
        controller.current?.liveWebView?.evaluateJavaScript(
            "setTimeout(() => { print(); window.zpReturned = (window.zpReturned || 0) + 1 }, 0); 0")
    }

    private func returned(_ then: @escaping (Int) -> Void) {
        controller.current?.liveWebView?.evaluateJavaScript("window.zpReturned || 0") { v, _ in then((v as? Int) ?? -1) }
    }

    private var printSheet: NSWindow? {
        guard let s = controller.window?.attachedSheet, !(s is NSSavePanel) else { return nil }
        return s
    }

    /// window.print() opens the native print sheet; the page waits until it
    /// closes. Right after, a new print() is ignored (cooldown); a page gets
    /// \(PagePrintGate.maxPerPage) sheets, then print() returns at once.
    private func pagePrint() {
        check(controller.window?.attachedSheet == nil, "no sheet left before window.print()")
        pagePrintCall()
        after(2.0) { [self] in
            guard let sheet = printSheet else { check(false, "window.print() opens the print sheet"); return finish() }
            check(true, "window.print() opens the print sheet")
            // The page's script is stopped inside print(): a script sent now
            // gets no answer until the sheet closes.
            var answered = false
            controller.current?.liveWebView?.evaluateJavaScript("1") { _, _ in answered = true }
            after(0.6) { [self] in
                check(!answered, "the page waits inside print() while the sheet is up")
                // Only the native sheet: a window shot would ask the waiting page to draw.
                let shot = URL(fileURLWithPath: output.deletingPathExtension().path + "-pageprint-sheet.png")
                if WindowShot.write(sheet, to: shot) { print("print-test: wrote \(shot.path)") }
                do {
                    controller.window?.endSheet(sheet, returnCode: .cancel)
                    after(0.8) { [self] in
                        returned { [self] n in
                            check(n == 1 && controller.window?.attachedSheet == nil, "Cancel: the sheet goes and print() returns (returned \(n))")
                            pagePrintCall() // within the cooldown
                            after(1.0) { [self] in
                                returned { [self] n in
                                    check(controller.window?.attachedSheet == nil && n == 2, "a print() right after is ignored (returned \(n))")
                                    pagePrintToFile()
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    /// What window.print() prints: the page, drawn while its script waits
    /// in print(). Same operation as the sheet's, saved to a file instead
    /// (the sheet's Print is greyed out with no printer set up).
    private func pagePrintToFile() {
        after(Double(PagePrintGate.cooldown) + 0.3) { [self] in
            let pdf = dir.appendingPathComponent("window-print-\(UUID().uuidString).pdf")
            controller.pagePrintToFileForTest = pdf
            pagePrintCall()
            after(4.0) { [self] in
                let text = PDFDocument(url: pdf)?.string ?? ""
                check(text.contains("PRINTMARKER-7Q4") && text.contains("PRINTEND-3K8"),
                      "window.print() prints the page, first to last line (\(text.count) characters)")
                try? FileManager.default.removeItem(at: pdf)
                returned { [self] n in
                    check(n == 3, "and print() returns when it's done (returned \(n))")
                    pagePrintCap(shown: 2)
                }
            }
        }
    }

    /// Past the cooldown each print() opens the sheet again, up to the cap.
    private func pagePrintCap(shown: Int) {
        after(Double(PagePrintGate.cooldown) + 0.3) { [self] in
            pagePrintCall()
            after(1.5) { [self] in
                if shown < PagePrintGate.maxPerPage {
                    guard let sheet = printSheet else { check(false, "print() number \(shown + 1) opens the sheet"); return finish() }
                    check(true, "print() number \(shown + 1) opens the sheet")
                    controller.window?.endSheet(sheet, returnCode: .cancel)
                    pagePrintCap(shown: shown + 1)
                } else {
                    returned { [self] n in
                        check(printSheet == nil && n == shown + 2,
                              "past \(PagePrintGate.maxPerPage) sheets, print() returns at once with no sheet (returned \(n))")
                        check(enabled("Print…"), "⌘P still works for the user")
                        backgroundPrint()
                    }
                }
            }
        }
    }

    private func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }

    /// A page in a background tab gets no sheet; print() returns at once.
    /// Then, in front, a tab closed under its print sheet: the page gets
    /// its answer, the sheet goes, nothing is left waiting.
    private func backgroundPrint() {
        controller.newTab(nil)
        guard let b = controller.current else { return finish() }
        controller.onFinishLoad = { [self] loaded in
            guard loaded === b else { return }
            controller.onFinishLoad = nil
            after(0.5) { [self] in
                controller.newTab(nil) // b goes to the background, with a fresh gate (typed load)
                after(0.5) { [self] in
                    b.liveWebView?.evaluateJavaScript("setTimeout(() => { print(); window.zpReturned = 1 }, 0); 0")
                    after(1.5) { [self] in
                        b.liveWebView?.evaluateJavaScript("window.zpReturned || 0") { [self] v, _ in
                            check(printSheet == nil && (v as? Int) == 1, "a background tab's print() gets no sheet and returns")
                            controller.select(b)
                            after(0.5) { [self] in closeUnderPrint(b) }
                        }
                    }
                }
            }
        }
        controller.open(page, typed: true)
    }

    private func closeUnderPrint(_ b: Tab) {
        b.liveWebView?.evaluateJavaScript("setTimeout(() => print(), 0); 0")
        after(1.5) { [self] in
            check(printSheet != nil && controller.isWaitingInPrint(b), "in front, its print() opens the sheet")
            controller.close(b)
            after(1.0) { [self] in
                check(controller.window?.attachedSheet == nil && controller.pagePrintsWaiting.isEmpty,
                      "closing the tab under its print sheet answers the page and takes the sheet away")
                finish()
            }
        }
    }

    private func finish() {
        print("print-test: \(failures == 0 ? "ALL PASS" : "\(failures) FAILED")")
        let code: Int32 = failures == 0 ? 0 : 1
        DispatchQueue.main.async { exit(code) }
    }
}
