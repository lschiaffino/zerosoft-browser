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

    /// Applies the saved "Print backgrounds" choice to `wv` (a print-only
    /// preference: it changes nothing on screen).
    static func applyPrintBackgrounds(to wv: WKWebView) {
        wv.configuration.preferences.shouldPrintBackgrounds = BrowserSettings.printBackgrounds(in: AppSettings.defaults)
    }

    @objc func printPage(_ sender: Any?) { showPrintSheet() }

    /// `configure` (tests) can send the job to a file instead of a printer.
    func showPrintSheet(configure: ((NSPrintInfo) -> Void)? = nil) {
        guard let wv = printableWebView, let window else { NSSound.beep(); return }
        Self.applyPrintBackgrounds(to: wv)
        let info = Self.pagePrintInfo()
        configure?(info)
        let op = Self.printOperation(for: wv, info: info)
        op.printPanel.addAccessoryController(PrintOptionsController(webView: wv))
        op.showsPrintPanel = true
        op.showsProgressPanel = true
        op.jobTitle = printJobTitle
        op.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
    }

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
    /// `beforeRun` (tests) gets the operation once it's set up, before it runs.
    func writePDF(of wv: WKWebView, to url: URL, progress: Bool, beforeRun: ((NSPrintOperation) -> Void)? = nil,
                  completion: @escaping (Bool) -> Void) {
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
        beforeRun?(op)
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

/// The print sheet's "Print backgrounds" checkbox, as in Safari's print
/// panel. The choice is kept (Export as PDF… uses it too) and applies to the
/// preview right away.
final class PrintOptionsController: NSViewController, NSPrintPanelAccessorizing {
    private weak var webView: WKWebView?
    let checkbox = NSButton(checkboxWithTitle: "Print backgrounds", target: nil, action: nil)

    /// KVO-observed by the print panel (see `keyPathsForValuesAffectingPreview`).
    @objc dynamic var printBackgrounds: Bool {
        didSet {
            BrowserSettings.setPrintBackgrounds(printBackgrounds, in: AppSettings.defaults)
            webView?.configuration.preferences.shouldPrintBackgrounds = printBackgrounds
            checkbox.state = printBackgrounds ? .on : .off
        }
    }

    init(webView: WKWebView) {
        self.webView = webView
        printBackgrounds = BrowserSettings.printBackgrounds(in: AppSettings.defaults)
        super.init(nibName: nil, bundle: nil)
        title = "Page" // the panel lists it under this name when space is short
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func loadView() {
        checkbox.target = self
        checkbox.action = #selector(toggled(_:))
        checkbox.state = printBackgrounds ? .on : .off
        checkbox.setAccessibilityHelp("Print the page's background colours and images.")
        checkbox.translatesAutoresizingMaskIntoConstraints = false
        let v = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 32))
        v.addSubview(checkbox)
        NSLayoutConstraint.activate([
            checkbox.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 20),
            checkbox.trailingAnchor.constraint(lessThanOrEqualTo: v.trailingAnchor, constant: -20),
            checkbox.topAnchor.constraint(equalTo: v.topAnchor, constant: 8),
            checkbox.bottomAnchor.constraint(equalTo: v.bottomAnchor, constant: -8),
        ])
        view = v
    }

    @objc func toggled(_ sender: NSButton) { printBackgrounds = sender.state == .on }

    func localizedSummaryItems() -> [[NSPrintPanel.AccessorySummaryKey: String]] {
        let s = BrowserSettings.printBackgroundsSummary(printBackgrounds)
        return [[.itemName: s.name, .itemDescription: s.value]]
    }

    func keyPathsForValuesAffectingPreview() -> Set<String> { ["printBackgrounds"] }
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
