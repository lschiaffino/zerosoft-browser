import AppKit
import BrowserCore
import WebKit

/// A tab's web view. It notes what the user drops on it from outside the
/// page, so the load WebKit starts for a drop the page didn't take is known
/// to be the user's (DroppedItem has the rules).
final class BrowserWebView: WKWebView {
    /// The last drop's openable items, and when (uptime seconds).
    var lastDrop: (urls: [URL], at: TimeInterval)?

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        noteDrop(sender)
        return super.performDragOperation(sender)
    }

    func noteDrop(_ sender: NSDraggingInfo) {
        let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self]) as? [URL] ?? []
        let accepted = DroppedItem.accepted(urls, fromPage: Self.isFromPage(sender.draggingSource))
        lastDrop = accepted.isEmpty ? nil : (accepted, ProcessInfo.processInfo.systemUptime)
    }

    /// A drag that started in a web view (a page's link, image or text).
    static func isFromPage(_ source: Any?) -> Bool {
        guard let view = source as? NSView else { return false }
        var v: NSView? = view
        while let cur = v {
            if cur is WKWebView { return true }
            v = cur.superview
        }
        return false
    }

    /// The dropped item a main-frame navigation is WebKit's load for. The
    /// first main-frame decision after a drop uses the drop up, matching or
    /// not (a drop the page took leaves nothing a later load could claim).
    func takeDrop(for action: WKNavigationAction) -> URL? {
        guard let drop = lastDrop, let url = action.request.url else { return nil }
        lastDrop = nil
        return DroppedItem.match(url, method: action.request.httpMethod, isOther: action.navigationType == .other,
                                 dropped: drop.urls, droppedAt: drop.at, now: ProcessInfo.processInfo.systemUptime)
    }
}

extension BrowserWindowController {
    /// WebKit's load for the file or link `item` dropped on `tab`'s page
    /// (already cancelled). Opened again by us: a file with Open File…'s
    /// one-file grant, a link the address bar's way, as the user's visit.
    /// A page holding unsent input keeps it: the item opens in a new tab
    /// instead (the probe runs in the agent world, so a page can only make
    /// itself look "dirty", never lose input). So do a pinned tab and a tab
    /// under a sheet. A newer navigation while the probe runs wins: the
    /// drop is dropped.
    func openDropped(_ item: URL, in tab: Tab, webView: WKWebView) {
        let decision = tab.mainFrameDecisions
        let open: (Bool?) -> Void = { [weak self, weak tab, weak webView] keeps in
            guard let self, let tab, let webView, tab.liveWebView === webView, !tab.closing,
                  self.tabs.contains(where: { $0 === tab }), tab.mainFrameDecisions == decision else { return }
            let newTab = DroppedItem.opensInNewTab(pageKeepsState: keeps, isPinned: tab.isPinned,
                                                   underSheet: self.window?.attachedSheet != nil)
                // The tab on screen took the drop; if another came to the front meanwhile, a new tab.
                || self.current !== tab
            if newTab {
                if item.isFileURL { self.openLocalFileInNewTab(item) } else { self.openDroppedLinkInNewTab(item) }
            } else if item.isFileURL {
                tab.load(item)
                self.window?.makeFirstResponder(webView)
            } else {
                tab.nextNavigationCountable = true // the user's own visit, as a link click
                self.open(item, typed: false)
            }
            self.syncChrome()
        }
        // The start page has nothing to lose.
        if tab.showsStartPage, tab.crashNotice == nil { return open(false) }
        webView.evaluateJavaScript(Tab.keepsAwakeJS, in: nil, in: Tab.agentWorld) { result in
            open((try? result.get()) as? Bool)
        }
    }

    private func openLocalFileInNewTab(_ url: URL) {
        guard LocalFile.canOpen(url) else { return }
        addTab(url: url)
        if let wv = current?.liveWebView { window?.makeFirstResponder(wv) }
    }

    private func openDroppedLinkInNewTab(_ url: URL) {
        makeTab().nextNavigationCountable = true
        open(url, typed: false) // in the new tab, now the current one
    }
}
