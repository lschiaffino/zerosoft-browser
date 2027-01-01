import AppKit
import BrowserCore
import WebKit

/// The dialog or file chooser on screen for a tab. `dismiss` ends it with
/// the "cancelled" answer; WebKit's completion handler is always called
/// exactly once (WebKit raises if one is dropped).
final class PageDialogState {
    weak var tab: Tab?
    let sheet: NSWindow
    /// Test aid: answer a file chooser with these files instead of the panel's.
    var testURLs: [URL]?
    init(tab: Tab, sheet: NSWindow) { self.tab = tab; self.sheet = sheet }
}

extension BrowserWindowController {
    // MARK: JavaScript dialogs

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        presentPageDialog(message: message, defaultText: nil, buttons: 1, frame: frame, in: webView) { _, _ in completionHandler() }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        presentPageDialog(message: message, defaultText: nil, buttons: 2, frame: frame, in: webView) { ok, _ in completionHandler(ok) }
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        presentPageDialog(message: prompt, defaultText: defaultText ?? "", buttons: 2, frame: frame, in: webView) { ok, text in
            completionHandler(ok ? text : nil)
        }
    }

    /// A tab-modal sheet whose title the browser writes from the frame's
    /// origin ("bank.test says", "An embedded page on ads.test says"); the
    /// page's text is plain, capped and cleaned (`PageDialogText`).
    private func presentPageDialog(message: String, defaultText: String?, buttons: Int, frame: WKFrameInfo, in webView: WKWebView,
                                   fullscreenExited: Bool = false, completion: @escaping (Bool, String?) -> Void) {
        guard let window, let tab = tabs.first(where: { $0.liveWebView === webView }) else {
            // A web view no longer in a tab (closed, window gone) still gets
            // its answer, slowly, so a loop in it can't spin.
            DispatchQueue.main.asyncAfter(deadline: .now() + DialogThrottle.maxDelay) { completion(false, nil) }
            return
        }
        // A dialog from a full-screen page: full screen ends first, as in
        // Chrome, so the sheet is seen on the browser window that names the site.
        if tab.isFullscreen, !fullscreenExited {
            tab.leaveFullscreen(before: .dialog) { [weak self, weak webView] in
                guard let self, let webView else { return completion(false, nil) }
                self.presentPageDialog(message: message, defaultText: defaultText, buttons: buttons, frame: frame, in: webView,
                                       fullscreenExited: true, completion: completion)
            }
            return
        }
        let site = tab.committedURL?.host?.lowercased() ?? ""
        let decision = tab.dialogGate.decide(site: site, isFrontTab: tab === current && window.isVisible,
                                             busy: window.attachedSheet != nil || pageDialog != nil)
        // Not shown: answered "cancelled", paced so a loop can't flood the main thread.
        guard case .show(let offerBlock) = decision else { tab.answerSuppressedDialog { completion(false, nil) }; return }
        tab.dialogGate.didShow()

        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = PageDialogText.title(frameHost: frame.securityOrigin.host, frameScheme: frame.securityOrigin.protocol,
                                                 topHost: site, isMainFrame: frame.isMainFrame)
        alert.informativeText = PageDialogText.message(message)
        alert.addButton(withTitle: "OK")
        if buttons > 1 { alert.addButton(withTitle: "Cancel") } // Escape cancels
        var field: NSTextField?
        if let defaultText {
            let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
            f.stringValue = PageDialogText.defaultValue(defaultText)
            f.lineBreakMode = .byTruncatingTail
            f.cell?.usesSingleLineMode = true
            alert.accessoryView = f
            field = f
        }
        if offerBlock {
            alert.showsSuppressionButton = true
            alert.suppressionButton?.title = "Don\u{2019}t allow more dialogs from this page"
        }
        let state = PageDialogState(tab: tab, sheet: alert.window)
        pageDialog = state
        alert.beginSheetModal(for: window) { [weak self, weak tab] response in
            if let self, self.pageDialog === state { self.pageDialog = nil }
            if alert.suppressionButton?.state == .on { tab?.dialogGate.block(site: site) }
            completion(response == .alertFirstButtonReturn, field?.stringValue ?? "")
        }
        // NSAlert can lose the default button's key during layout: set the
        // keys once it is on screen. Return = OK, Escape = Cancel.
        alert.buttons[0].keyEquivalent = "\r"
        if buttons > 1 { alert.buttons[1].keyEquivalent = "\u{1b}" }
        if let field { alert.window.makeFirstResponder(field) }
    }

    // MARK: File chooser (<input type=file>)

    /// The system open panel as a sheet, naming the site that asks. Only the
    /// tab in front may open one; WebKit already requires a click for it.
    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        presentOpenPanel(parameters, frame: frame, in: webView, completionHandler: completionHandler)
    }

    private func presentOpenPanel(_ parameters: WKOpenPanelParameters, frame: WKFrameInfo, in webView: WKWebView,
                                  fullscreenLeftOn page: URL?? = nil, completionHandler: @escaping ([URL]?) -> Void) {
        guard let window, let tab = tabs.first(where: { $0.liveWebView === webView }), tab === current,
              window.attachedSheet == nil, pageDialog == nil else { completionHandler(nil); return }
        // Asked before full screen ended: still the same page (one that
        // navigated meanwhile would be named as the asker instead).
        if let page, tab.committedURL != page { completionHandler(nil); return }
        // The open panel would come up behind WebKit's full-screen window:
        // full screen ends first (a file dialog over a full-screen page also
        // hides which site asks: Firefox CVE-2023-4051).
        if tab.isFullscreen {
            // Still full screen after the wait (a hung page): refused.
            guard page == nil else { completionHandler(nil); return }
            let asked = tab.committedURL
            tab.leaveFullscreen(before: .fileChooser) { [weak self, weak webView] in
                guard let self, let webView else { return completionHandler(nil) }
                self.presentOpenPanel(parameters, frame: frame, in: webView, fullscreenLeftOn: .some(asked), completionHandler: completionHandler)
            }
            return
        }
        let site = tab.committedURL?.host?.lowercased() ?? ""
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        // <input webkitdirectory> picks folders (WebKit sends their files).
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.canChooseFiles = !parameters.allowsDirectories
        panel.resolvesAliases = true
        // A package (.app, .photoslibrary) is a folder: never sent whole as "a file".
        panel.treatsFilePackagesAsDirectories = true
        panel.message = FileChooserText.message(frameHost: frame.securityOrigin.host, topHost: site, isMainFrame: frame.isMainFrame,
                                                multiple: parameters.allowsMultipleSelection, directories: parameters.allowsDirectories)
        panel.prompt = "Choose"
        let receiver = FileChooserText.receiver(frameHost: frame.securityOrigin.host, topHost: site, isMainFrame: frame.isMainFrame)
        let state = PageDialogState(tab: tab, sheet: panel)
        pageDialog = state
        panel.beginSheetModal(for: window) { [weak self, weak tab] response in
            if let self, self.pageDialog === state { self.pageDialog = nil }
            let urls = state.testURLs ?? (response == .OK ? panel.urls : [])
            guard !urls.isEmpty else { completionHandler(nil); return }
            guard parameters.allowsDirectories else { completionHandler(urls); return }
            // A folder hands the site every file inside it: say how many first.
            // Fails closed: no window or tab, nothing is sent.
            guard let self, let tab else { completionHandler(nil); return }
            self.confirmFolderUpload(urls, site: receiver, tab: tab, completion: completionHandler)
        }
    }

    /// "Upload 1,234 files to site?" (Cancel is the default) before a folder
    /// goes to a page. Files are counted off the main thread, capped.
    private func confirmFolderUpload(_ urls: [URL], site: String, tab: Tab, completion: @escaping ([URL]?) -> Void) {
        // The question is only asked over the same page that asked for the folder.
        let page = tab.committedURL
        let webView = tab.liveWebView
        DispatchQueue.global(qos: .userInitiated).async {
            let count = FolderCount.regularFiles(in: urls, cap: FileChooserText.folderCountCap)
            DispatchQueue.main.async { [weak self, weak tab] in
                guard let self, let tab, let window = self.window, tab === self.current,
                      tab.committedURL == page, tab.liveWebView === webView, webView?.isLoading == false,
                      window.attachedSheet == nil, self.pageDialog == nil else { completion(nil); return }
                let alert = NSAlert()
                alert.alertStyle = .warning
                let q = FileChooserText.folderQuestion(count: count, folders: urls.map(\.lastPathComponent), site: site)
                alert.messageText = q.title
                alert.informativeText = q.detail
                alert.addButton(withTitle: "Cancel")
                alert.addButton(withTitle: "Upload")
                let state = PageDialogState(tab: tab, sheet: alert.window)
                self.pageDialog = state
                alert.beginSheetModal(for: window) { [weak self] response in
                    if let self, self.pageDialog === state { self.pageDialog = nil }
                    completion(response == .alertSecondButtonReturn ? urls : nil)
                }
                alert.buttons[0].keyEquivalent = "\r"
                alert.buttons[1].keyEquivalent = ""
            }
        }
    }

    // MARK: Lifetime

    /// Ends the open dialog or chooser with the cancelled answer, if it
    /// belongs to `tab` (or any tab when nil): the tab is closing, going to
    /// the background, or the window is closing.
    func dismissPageDialog(for tab: Tab? = nil) {
        // Called with a tab when its page leaves (navigation, commit, crash,
        // close, move): a question waiting to be asked goes too.
        tab?.refuseWaitingQuestion()
        guard let state = pageDialog, tab == nil || state.tab === tab || state.tab == nil else { return }
        pageDialog = nil
        window?.endSheet(state.sheet, returnCode: .cancel)
    }

    /// Test aid (--dialog-test): answers the open file chooser with `urls`.
    func answerFileChooserForTest(_ urls: [URL]) {
        guard let state = pageDialog, state.sheet is NSOpenPanel else { return }
        state.testURLs = urls
        pageDialog = nil
        window?.endSheet(state.sheet, returnCode: .OK)
    }
}
