import AppKit
import BrowserCore
import UniformTypeIdentifiers
import WebKit

/// File ▸ Print… (⌘P) and File ▸ Export as PDF…. Both go through WebKit's
/// print operation, so the page's own `@media print` style applies and the
/// PDF is paginated exactly like paper. Nothing leaves the machine.
extension BrowserWindowController {
    /// The page on screen, if it can be printed: a live page (the start page
    /// counts) that answers, not a crashed tab showing our crash panel, and
    /// no sheet already over the window.
    var printableWebView: WKWebView? {
        guard let tab = current, tab.crashNotice == nil, !tab.unresponsive.isUnresponsive,
              window?.attachedSheet == nil else { return nil }
        return tab.liveWebView
    }

    /// The name Export as PDF… suggests (and the print panel's Save as PDF uses).
    var suggestedPDFName: String { PageExport.pdfName(title: current?.title, url: current?.url) }

    /// The print job's title. CUPS keeps finished jobs' titles in its
    /// history, so a private window's page is never named there.
    var printJobTitle: String {
        current?.isPrivate == true ? "Untitled" : String(suggestedPDFName.dropLast(4))
    }

    /// Fit the page width to the paper, as Safari does; no header or footer,
    /// so neither the title nor the address is printed on every page.
    static func pagePrintInfo() -> NSPrintInfo {
        let info = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo()
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        info.isHorizontallyCentered = true
        info.isVerticallyCentered = false
        info.dictionary()[NSPrintInfo.AttributeKey.headerAndFooter] = false
        return info
    }

    /// A print operation for `wv`. WKWebView's print view comes back with a
    /// zero frame, and run that way it prints blank pages.
    static func printOperation(for wv: WKWebView, info: NSPrintInfo) -> NSPrintOperation {
        let op = wv.printOperation(with: info)
        op.view?.frame = wv.bounds
        return op
    }

    /// Applies Settings ▸ General ▸ "Print backgrounds" to `wv` (a
    /// print-only preference: it changes nothing on screen). Set before the
    /// print operation exists: WebKit keeps the pages it laid out, so a
    /// change made while a print sheet is up would only reach the next print.
    static func applyPrintBackgrounds(to wv: WKWebView) {
        wv.configuration.preferences.shouldPrintBackgrounds = BrowserSettings.printBackgrounds(in: AppSettings.defaults)
    }

    @objc func printPage(_ sender: Any?) {
        guard let wv = printableWebView, let window else { NSSound.beep(); return }
        Self.applyPrintBackgrounds(to: wv)
        let op = Self.printOperation(for: wv, info: Self.pagePrintInfo())
        op.showsPrintPanel = true
        op.showsProgressPanel = true
        op.jobTitle = printJobTitle
        op.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
    }

    /// `window.print()` from the page (WebKit SPI: WKUIDelegatePrivate).
    /// The page waits in print() until `completionHandler` runs. The same
    /// native print sheet as ⌘P, if `PagePrintGate` allows it; otherwise the
    /// page gets its answer at once, as if the user cancelled. The whole
    /// page prints, also when a frame asked.
    @objc(_webView:printFrame:pdfFirstPageSize:completionHandler:)
    func pageAskedToPrint(_ webView: WKWebView, printFrame frame: AnyObject?, pdfFirstPageSize size: CGSize,
                          completionHandler: @escaping () -> Void) {
        // From a full-screen page: full screen goes off screen first, so the
        // sheet isn't hidden behind it while the page waits in print().
        // Only when the sheet would be shown (its gate first): a refused
        // print(), from a silenced page or an embedded ad, keeps full screen.
        if let tab = tabs.first(where: { $0.liveWebView === webView }), tab.isFullscreen, !tab.printLeftFullscreen, let window,
           tab.printGate.allows(isFrontTab: tab === current && window.isVisible && !window.isMiniaturized && !NSApp.isHidden,
                                busy: window.attachedSheet != nil || pageDialog != nil,
                                silenced: tab.dialogGate.silenced, now: ProcessInfo.processInfo.systemUptime) {
            tab.printLeftFullscreen = true
            let asked = tab.committedURL
            // The page waits in print(), so WebKit is still "exiting" when the
            // sheet goes up: the flag lets this second pass through.
            tab.leaveFullscreen(before: .print) { [weak self, weak webView, weak tab] in
                defer { tab?.printLeftFullscreen = false }
                guard let self, let webView, tab?.committedURL == asked else { return completionHandler() }
                self.pageAskedToPrint(webView, printFrame: frame, pdfFirstPageSize: size, completionHandler: completionHandler)
            }
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        guard let tab = tabs.first(where: { $0.liveWebView === webView }), let window,
              tab.printGate.allows(isFrontTab: tab === current && window.isVisible && !window.isMiniaturized && !NSApp.isHidden,
                                   busy: window.attachedSheet != nil || pageDialog != nil,
                                   silenced: tab.dialogGate.silenced, now: now),
              let wv = printableWebView, wv === webView else {
            completionHandler()
            return
        }
        tab.printGate.didShow()
        Self.applyPrintBackgrounds(to: wv)
        let info = Self.pagePrintInfo()
        if let file = pagePrintToFileForTest {
            pagePrintToFileForTest = nil
            info.jobDisposition = .save
            info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = file
        }
        let op = Self.printOperation(for: wv, info: info)
        op.showsPrintPanel = info.jobDisposition != .save
        op.showsProgressPanel = true
        op.jobTitle = printJobTitle
        pagePrintsWaiting[ObjectIdentifier(op)] = (tab, completionHandler)
        op.runModal(for: window, delegate: self, didRun: #selector(pagePrintDidRun(_:success:contextInfo:)), contextInfo: nil)
    }

    /// AppKit may call this off the main thread (a print with no panel).
    @objc func pagePrintDidRun(_ op: NSPrintOperation, success: Bool, contextInfo: UnsafeMutableRawPointer?) {
        let key = ObjectIdentifier(op)
        DispatchQueue.main.async { [weak self] in self?.answerPagePrint(key) }
    }

    /// The page gets its answer once, and its tab's gate records the close.
    private func answerPagePrint(_ key: ObjectIdentifier) {
        guard let waiting = pagePrintsWaiting.removeValue(forKey: key) else { return }
        waiting.tab?.printGate.didClose(now: ProcessInfo.processInfo.systemUptime)
        waiting.done()
    }

    /// A tab (or, with nil, the whole window) going away while its page
    /// waits in print(): the page gets its answer now and the sheet goes.
    /// WebKit requires the answer; AppKit may not report a sheet ended by
    /// a closing window.
    func endPagePrints(for tab: Tab?) {
        let keys = pagePrintsWaiting.filter { tab == nil || $0.value.tab === tab || $0.value.tab == nil }.map(\.key)
        guard !keys.isEmpty else { return }
        keys.forEach(answerPagePrint)
        if let window, let sheet = window.attachedSheet, !(sheet is NSSavePanel) { window.endSheet(sheet, returnCode: .cancel) }
    }

    /// The page in `tab` is waiting inside print() (not hung).
    func isWaitingInPrint(_ tab: Tab) -> Bool { pagePrintsWaiting.values.contains { $0.tab === tab } }

    @objc func exportPDF(_ sender: Any?) {
        guard printableWebView != nil, let window, let tab = current else { NSSound.beep(); return }
        let page = ExportedPage(tab)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = suggestedPDFName
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            // After the save sheet has gone: the print operation runs on the window.
            DispatchQueue.main.async { self?.finishExport(of: page, to: url, progress: true) }
        }
    }

    /// What Export as PDF… was asked for: that tab, showing that page.
    struct ExportedPage {
        weak var tab: Tab?
        let generation: Int
        let url: URL?
        init(_ tab: Tab) { self.tab = tab; generation = tab.pageGeneration; url = tab.url }
    }

    /// Writes the page chosen in Export as PDF… to `url`, if it's still the
    /// page on screen (it may have navigated, crashed or closed while the
    /// save panel was open); otherwise says so and writes nothing.
    func finishExport(of page: ExportedPage, to url: URL, progress: Bool, completion: ((Bool) -> Void)? = nil) {
        guard let tab = page.tab, tab === current, tab.pageGeneration == page.generation, tab.url == page.url,
              let wv = printableWebView else {
            exportFailed("The page changed before it could be exported. Try again.")
            completion?(false); return
        }
        writePDF(of: wv, to: url, progress: progress) { [weak self] ok in
            if !ok { self?.exportFailed("Check that you can write to the folder you chose.") }
            completion?(ok)
        }
    }

    private func exportFailed(_ detail: String) {
        guard let window, window.attachedSheet == nil else { return }
        let alert = NSAlert()
        alert.messageText = "The page couldn't be exported as PDF."
        alert.informativeText = detail
        alert.beginSheetModal(for: window)
    }

    /// Writes `wv` as a paginated PDF to `url`: first to a hidden file next
    /// to it, which then replaces `url` only once complete, so a failed write
    /// never leaves a half file or reports an old one as new. With
    /// `progress`, a progress sheet with Cancel shows (a page that runs to
    /// thousands of pages can be stopped).
    func writePDF(of wv: WKWebView, to url: URL, progress: Bool, completion: @escaping (Bool) -> Void) {
        guard let window else { completion(false); return }
        let fm = FileManager.default
        let temp = url.deletingLastPathComponent().appendingPathComponent(".zerosoft-export-\(UUID().uuidString).pdf")
        let info = Self.pagePrintInfo()
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = temp
        Self.applyPrintBackgrounds(to: wv)
        let op = Self.printOperation(for: wv, info: info)
        op.showsPrintPanel = false
        op.showsProgressPanel = progress
        op.jobTitle = printJobTitle
        let done = PrintCompletion { ok in
            defer { try? fm.removeItem(at: temp) }
            guard ok, let size = (try? fm.attributesOfItem(atPath: temp.path))?[.size] as? NSNumber, size.intValue > 0 else {
                completion(false); return
            }
            do {
                if fm.fileExists(atPath: url.path) { _ = try fm.replaceItemAt(url, withItemAt: temp) }
                else { try fm.moveItem(at: temp, to: url) }
                completion(true)
            } catch {
                completion(false)
            }
        }
        // The context keeps the callback object alive until AppKit calls it.
        op.runModal(for: window, delegate: done,
                    didRun: #selector(PrintCompletion.printOperationDidRun(_:success:contextInfo:)),
                    contextInfo: Unmanaged.passRetained(done).toOpaque())
    }
}

final class PrintCompletion: NSObject {
    let completion: (Bool) -> Void
    init(_ completion: @escaping (Bool) -> Void) { self.completion = completion }

    /// Run as a sheet with no print panel, AppKit finishes the operation on
    /// a thread of its own and calls this there (seen in --print-test): hop
    /// to the main thread before touching files' callers or any UI.
    @objc func printOperationDidRun(_ op: NSPrintOperation, success: Bool, contextInfo: UnsafeMutableRawPointer?) {
        let retained = contextInfo.map { Unmanaged<PrintCompletion>.fromOpaque($0) }
        DispatchQueue.main.async {
            self.completion(success)
            retained?.release()
        }
    }
}
