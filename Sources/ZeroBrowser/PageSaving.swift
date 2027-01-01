import AppKit
import BrowserCore
import UniformTypeIdentifiers
import WebKit

/// File ▸ Save As… (⌘S), as in Safari: a save sheet with a Format popup,
/// Web Archive (the page with its images and styles, one file) or Page
/// Source (the bytes the server sent). The page is read once, when ⌘S is
/// pressed, by WebKit (no script runs in the page). Every saved file is
/// quarantined as a web download, as our downloads are: a web archive holds
/// the site's scripts, and macOS opens a quarantined one sandboxed (Safari
/// doesn't quarantine its own saves). Nothing leaves the machine.
extension BrowserWindowController {
    /// The format picked last, offered first next time (memory only).
    static var lastSaveFormat: PageSave.Format = .webArchive

    /// The page on screen, if it can be saved: a printable page (live,
    /// answering, no sheet up) at an http(s) address.
    var savableWebView: WKWebView? {
        guard let wv = printableWebView, PageSave.canSave(current?.url) else { return nil }
        return wv
    }

    /// `page` is still what the window shows: same tab in front, same commit.
    func isStillOnScreen(_ page: ExportedPage) -> Bool {
        guard let tab = page.tab, tab === current, tab.pageGeneration == page.generation, tab.url == page.url,
              printableWebView != nil else { return false }
        return true
    }

    /// What ⌘S read from the page: the web archive (WebKit serializes the
    /// page as it is now, scripts' changes included) and, separately, the
    /// main resource's bytes as the server sent them (Page Source).
    struct SavedPage {
        let archive: Data
        let source: Data?
        let mimeType: String?

        /// The MIME type Page Source is offered for: nil (greyed out) without
        /// the original bytes, or for a page that isn't text.
        var sourceMimeType: String? {
            source == nil || PageSave.sourceExtension(mimeType: mimeType) == nil ? nil : mimeType
        }
    }

    /// The main resource's bytes as received (WebKit SPI, WKWebViewPrivate:
    /// `_getMainResourceDataWithCompletionHandler:`). Nil if this WebKit
    /// doesn't have it: Page Source is then greyed out, never faked from the DOM.
    func mainResourceData(of wv: WKWebView, _ done: @escaping (Data?) -> Void) {
        let sel = NSSelectorFromString("_getMainResourceDataWithCompletionHandler:")
        guard wv.responds(to: sel), let imp = wv.method(for: sel) else { return done(nil) }
        typealias Fn = @convention(c) (AnyObject, Selector, @escaping @convention(block) (NSData?, NSError?) -> Void) -> Void
        let block: @convention(block) (NSData?, NSError?) -> Void = { data, _ in
            DispatchQueue.main.async { done(data.map { $0 as Data }) }
        }
        unsafeBitCast(imp, to: Fn.self)(wv, sel, block)
    }

    /// Reads the page for Save As…: its web archive, then its source.
    func readForSave(_ wv: WKWebView, _ done: @escaping (SavedPage?) -> Void) {
        wv.createWebArchiveData { [weak self, weak wv] result in
            guard let self, let wv, case .success(let archive) = result, !archive.isEmpty else { return done(nil) }
            self.mainResourceData(of: wv) { source in
                // The archive holds every image and video of the page: parse it
                // for its MIME type off the main thread, so ⌘S never freezes
                // the window on a big page.
                DispatchQueue.global(qos: .userInitiated).async {
                    let mime = PageSave.mainResource(ofArchive: archive)?.mimeType
                    DispatchQueue.main.async { done(SavedPage(archive: archive, source: source, mimeType: mime)) }
                }
            }
        }
    }

    @objc func savePageAs(_ sender: Any?) {
        guard let wv = savableWebView, let tab = current else { NSSound.beep(); return }
        let page = ExportedPage(tab)
        readForSave(wv) { [weak self] saved in
            // The window closed or was hidden meanwhile: no sheet on it.
            guard let self, let window = self.window, window.isVisible, !window.isMiniaturized else { return }
            // Something else took the window meanwhile (a second ⌘S, a page's dialog).
            guard window.attachedSheet == nil else { return }
            guard self.isStillOnScreen(page) else {
                return self.saveFailed("The page changed before it could be saved. Try again.")
            }
            guard let saved else { return self.saveFailed("This page can't be saved.") }
            self.showSavePanel(for: page, saved: saved, in: window)
        }
    }

    private func showSavePanel(for page: ExportedPage, saved: SavedPage, in window: NSWindow) {
        let mime = saved.sourceMimeType
        let panel = NSSavePanel()
        panel.isExtensionHidden = false
        panel.canSelectHiddenExtension = false
        let format = PageSave.fileExtension(Self.lastSaveFormat, mimeType: mime) == nil ? .webArchive : Self.lastSaveFormat
        let chooser = SaveFormatChooser(panel: panel, mimeType: mime, format: format,
                                        title: page.tab?.title, url: page.url)
        panel.accessoryView = chooser.view
        panel.beginSheetModal(for: window) { [weak self] response in
            // The chooser lives until the sheet ends (the closure holds it).
            let chosen = chooser.format
            guard response == .OK, let url = panel.url, let self else { return }
            Self.lastSaveFormat = chosen
            DispatchQueue.main.async {
                if let problem = self.finishSave(of: page, saved, format: chosen, to: url) { self.saveFailed(problem) }
            }
        }
    }

    /// Writes the saved page to `url` if it's still the page on screen.
    /// Returns nil on success, or what to tell the user. The file is created
    /// empty next to `url` under a hidden name, quarantined, filled, and only
    /// then moved over `url`: an older file there is replaced only by a
    /// complete one (keeping its permissions), and the page's bytes never sit
    /// in an unquarantined file, even after a crash mid-write.
    func finishSave(of page: ExportedPage, _ saved: SavedPage, format: PageSave.Format, to url: URL) -> String? {
        guard isStillOnScreen(page) else { return "The page changed before it could be saved. Try again." }
        let data: Data
        switch format {
        case .webArchive:
            data = saved.archive
        case .pageSource:
            guard let source = saved.source, saved.sourceMimeType != nil else { return "This page has no source to save." }
            data = source
        }
        let fm = FileManager.default
        let temp = url.deletingLastPathComponent().appendingPathComponent(".zerosoft-save-\(UUID().uuidString)")
        do {
            guard fm.createFile(atPath: temp.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
                throw CocoaError(.fileWriteUnknown)
            }
            try DownloadManager.quarantine(temp)
            let handle = try FileHandle(forWritingTo: temp)
            defer { try? handle.close() }
            try handle.write(contentsOf: data)
            try handle.close()
            let old = try? fm.attributesOfItem(atPath: url.path)
            let mode = (old?[.posixPermissions] as? NSNumber)?.int16Value ?? Int16(0o666 & ~Self.umask)
            try fm.setAttributes([.posixPermissions: mode], ofItemAtPath: temp.path)
            if old != nil {
                _ = try fm.replaceItemAt(url, withItemAt: temp, options: .usingNewMetadataOnly)
            } else {
                try fm.moveItem(at: temp, to: url)
            }
        } catch {
            try? fm.removeItem(at: temp)
            return "Check that you can write to the folder you chose."
        }
        // The move keeps the xattr (checked in --save-test). Never leave an
        // unquarantined web file behind if some volume dropped it.
        if getxattr(url.path, "com.apple.quarantine", nil, 0, 0, 0) <= 0, (try? DownloadManager.quarantine(url)) == nil {
            try? fm.removeItem(at: url)
            return "The file couldn't be marked as coming from the web, so it wasn't kept."
        }
        return nil
    }

    /// The process's file-creation mask (read without changing it for good).
    static var umask: Int {
        let m = Darwin.umask(0o022)
        _ = Darwin.umask(m)
        return Int(m)
    }

    private func saveFailed(_ detail: String) {
        guard let window, window.attachedSheet == nil else { return }
        let alert = NSAlert()
        alert.messageText = "The page couldn't be saved."
        alert.informativeText = detail
        alert.beginSheetModal(for: window)
    }
}

/// The save sheet's Format popup. Changing it swaps the extension in the
/// name field and the file type, as Safari's does. Page Source is greyed
/// out for a page that isn't text (an image or PDF in the tab).
final class SaveFormatChooser: NSObject {
    private weak var panel: NSSavePanel?
    private let mimeType: String?
    private(set) var format: PageSave.Format
    let popup = NSPopUpButton(frame: .zero, pullsDown: false)
    let view: NSView

    init(panel: NSSavePanel, mimeType: String?, format: PageSave.Format, title: String?, url: URL?) {
        self.panel = panel
        self.mimeType = mimeType
        self.format = format
        let label = NSTextField(labelWithString: "Format:")
        let row = NSStackView(views: [label, popup])
        row.orientation = .horizontal
        row.spacing = 8
        row.edgeInsets = NSEdgeInsets(top: 10, left: 20, bottom: 10, right: 20)
        view = row
        super.init()
        popup.autoenablesItems = false
        for f in PageSave.Format.allCases {
            popup.addItem(withTitle: f.title)
            popup.lastItem?.tag = f.rawValue
            popup.lastItem?.isEnabled = PageSave.fileExtension(f, mimeType: mimeType) != nil
        }
        popup.selectItem(withTag: format.rawValue)
        popup.target = self
        popup.action = #selector(formatChanged(_:))
        row.setFrameSize(row.fittingSize)
        panel.allowedContentTypes = [Self.type(format, mimeType)]
        panel.nameFieldStringValue = PageSave.suggestedName(title: title, url: url, format: format, mimeType: mimeType)
    }

    static func type(_ format: PageSave.Format, _ mime: String?) -> UTType {
        switch format {
        case .webArchive: return .webArchive
        case .pageSource:
            switch PageSave.sourceExtension(mimeType: mime) {
            case "xhtml": return UTType(filenameExtension: "xhtml") ?? .html
            case "txt": return .plainText
            default: return .html
            }
        }
    }

    @objc func formatChanged(_ sender: NSPopUpButton) {
        guard let new = PageSave.Format(rawValue: sender.selectedTag()), new != format, let panel,
              let oldExt = PageSave.fileExtension(format, mimeType: mimeType),
              let newExt = PageSave.fileExtension(new, mimeType: mimeType) else { return }
        let name = PageSave.renamed(panel.nameFieldStringValue, from: oldExt, to: newExt)
        format = new
        panel.allowedContentTypes = [Self.type(new, mimeType)]
        panel.nameFieldStringValue = name
    }
}
