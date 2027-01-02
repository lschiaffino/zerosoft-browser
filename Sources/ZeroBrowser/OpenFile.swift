import AppKit
import BrowserCore
import UniformTypeIdentifiers
import WebKit

/// File ▸ Open File… (⌘O), as in Safari: a saved web archive or page, a PDF,
/// a text file or an image, from disk (LocalFile has the rules). The file
/// opens in the tab on screen when that's the start page, else in a new
/// tab. WebKit gets read access to that one file and the page's scripts
/// can't read other files; a web archive runs no JavaScript; nothing goes
/// into history or the saved session.
extension BrowserWindowController {
    /// The kinds the panel offers (the ones LocalFile opens).
    static var openFileTypes: [UTType] {
        LocalFile.openableExtensions.compactMap { UTType(filenameExtension: $0) }
    }

    @objc func openFile(_ sender: Any?) {
        guard let window, window.attachedSheet == nil else { NSSound.beep(); return }
        if let hook = openFilePanelForTest {
            if let url = hook() { openLocalFile(url) }
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = Self.openFileTypes
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.openLocalFile(url)
        }
    }

    /// Opens `url` (a file the user chose): in the start-page tab on screen,
    /// else in a new tab. Anything LocalFile doesn't open beeps.
    func openLocalFile(_ url: URL) {
        guard LocalFile.canOpen(url) else { NSSound.beep(); return }
        if let tab = current, tab.showsStartPage, tab.crashNotice == nil {
            tab.load(url)
        } else {
            addTab(url: url)
        }
        // The page takes the keyboard, as after a typed address.
        if let wv = current?.liveWebView { window?.makeFirstResponder(wv) }
        syncChrome()
    }

    /// A navigation to a file: URL, in any frame. Only the file the tab's
    /// own `loadFile` is loading goes ahead. The user's own Back/Forward or
    /// Reload onto a file (a restored back list holds one, or the page is a
    /// file) is reissued through `loadFile`, so WebKit never loads a file
    /// with read access it picks itself. Anything else is refused: a file
    /// page sending the tab or a frame to another file, a link, window.open,
    /// a page's own history.back() or reload(), and (for now) #fragment
    /// jumps within a local page.
    func fileNavigationAllowed(_ action: WKNavigationAction, in webView: WKWebView) -> Bool {
        guard let url = action.request.url, let tab = tabs.first(where: { $0.liveWebView === webView }) else { return false }
        let isMain = action.targetFrame?.isMainFrame == true
        let file = LocalFile.readAccess(for: url)
        let expected = tab.expectedFile
        // One decision per expected load: whatever comes first uses it up.
        if isMain { tab.expectedFile = nil }
        if isMain, let expected, expected == file { return true }
        let mark = tab.userResend
        let byUser = mark?.matches(Self.resubmissionKind(action.navigationType), now: ProcessInfo.processInfo.systemUptime) == true
            && (action.navigationType == .reload || mark?.isFor(url) == true)
        if isMain, byUser, action.navigationType == .backForward || action.navigationType == .reload, LocalFile.canOpen(url) {
            tab.userResend = nil
            tab.fileReissuesForTest += 1
            DispatchQueue.main.async { [weak tab, weak webView] in
                guard let tab, let webView, tab.liveWebView === webView else { return }
                tab.loadFile(url, in: webView)
            }
        }
        return false
    }
}
