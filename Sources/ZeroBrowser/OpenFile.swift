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
    /// a page's own history.back() or reload() onto a file.
    ///
    /// What stays in the file on screen goes ahead, as in Safari and Chrome:
    /// a #fragment link or `location.hash` in the main frame
    /// (`LocalFile.staysInFile`), a scroll within the document. Back/Forward
    /// between a document's own anchors never asks this policy (WebKit
    /// handles it in the page); one that does ask is a load of an earlier
    /// document, and goes the Back/Forward way above. While one of our file
    /// loads still waits for its decision, a jump is refused and the load
    /// keeps that decision. Should WebKit start a load for a jump after all,
    /// `fileJumpStartedLoad` stops it.
    func fileNavigationAllowed(_ action: WKNavigationAction, in webView: WKWebView) -> Bool {
        guard let url = action.request.url, let tab = tabs.first(where: { $0.liveWebView === webView }) else { return false }
        let isMain = action.targetFrame?.isMainFrame == true
        let file = LocalFile.readAccess(for: url)
        let expected = tab.expectedFile
        let type = action.navigationType
        let mark = tab.userResend
        let byUser = mark?.matches(Self.resubmissionKind(action.navigationType), now: ProcessInfo.processInfo.systemUptime) == true
            && (action.navigationType == .reload || mark?.isFor(url) == true)
        if isMain { tab.sameFileJump = nil }
        if isMain, expected == nil, type == .linkActivated || type == .other,
           let shown = tab.committedURL, webView.url.map({ LocalFile.staysInFile($0, from: shown, history: true) }) == true,
           LocalFile.staysInFile(url, from: shown, history: false) {
            tab.fileFragmentJumpsForTest += 1
            tab.sameFileJump = url
            return true
        }
        // A jump while our own file load waits: refused, and the load keeps its decision.
        if isMain, expected != nil, type == .linkActivated || type == .other,
           LocalFile.staysInFile(url, from: tab.committedURL, history: false) { return false }
        // One decision per expected load: whatever comes first uses it up.
        if isMain { tab.expectedFile = nil }
        if isMain, let expected, expected == file { return true }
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

    /// A main-frame load started (didStartProvisionalNavigation). A jump the
    /// policy let through as staying in the file never starts one; if one
    /// does (WebKit took it for a new document), it is stopped, as a page's
    /// own reload() is refused: only `loadFile` loads a file.
    func fileJumpStartedLoad(in tab: Tab, webView: WKWebView) {
        guard let jump = tab.sameFileJump else { return }
        tab.sameFileJump = nil
        guard let url = webView.url, LocalFile.staysInFile(url, from: jump, history: true) else { return }
        webView.stopLoading()
        tab.fileJumpLoadsStoppedForTest += 1
    }
}
