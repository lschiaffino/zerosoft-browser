import AppKit
import BrowserCore
import WebKit

/// Open Link in New Tab / New Window (and, with ⌥ in a normal window, New
/// Private Window) in a link's context menu, in place of WebKit's lone
/// "Open Link in New Window", which went through the pop-up path and
/// never opened a window of ours. The same for an image's "Open Image in
/// New Window": Open Image in New Tab and New Window, as in Safari.
extension BrowserWindowController {
    static let webKitOpenLinkInNewWindowIdentifier = NSUserInterfaceItemIdentifier("WKMenuItemIdentifierOpenLinkInNewWindow")
    static func openLinkIdentifier(_ item: LinkMenu.Item) -> NSUserInterfaceItemIdentifier {
        switch item {
        case .newTab: NSUserInterfaceItemIdentifier("zsOpenLinkInNewTab")
        case .newWindow: NSUserInterfaceItemIdentifier("zsOpenLinkInNewWindow")
        case .newPrivateWindow: NSUserInterfaceItemIdentifier("zsOpenLinkInNewPrivateWindow")
        }
    }
    static let webKitOpenImageInNewWindowIdentifier = NSUserInterfaceItemIdentifier("WKMenuItemIdentifierOpenImageInNewWindow")
    static func openImageIdentifier(_ item: LinkMenu.Item) -> NSUserInterfaceItemIdentifier {
        switch item {
        case .newTab: NSUserInterfaceItemIdentifier("zsOpenImageInNewTab")
        case .newWindow: NSUserInterfaceItemIdentifier("zsOpenImageInNewWindow")
        case .newPrivateWindow: NSUserInterfaceItemIdentifier("zsOpenImageInNewPrivateWindow")
        }
    }

    /// What a menu item opens, and from where: the page that showed the menu.
    final class LinkMenuTarget: NSObject {
        let link: URL
        let item: LinkMenu.Item
        /// The page the menu was opened on; the item does nothing once the tab has left it.
        let page: URL?
        weak var webView: WKWebView?
        init(link: URL, item: LinkMenu.Item, page: URL?, webView: WKWebView) {
            self.link = link
            self.item = item
            self.page = page
            self.webView = webView
        }
    }

    /// Replaces WebKit's item, in place, for web links. Anything else (no
    /// such item in a future WebKit, a javascript: link) stays as it was.
    /// Only for a link in the page itself: one inside an embedded frame
    /// (an ad, a sandbox without allow-popups) keeps WebKit's menu, or the
    /// top page would be asking for it (its SameSite cookies, its pop-up
    /// rights), as ⌘-click there loads in the frame.
    func addOpenLinkItems(to menu: NSMenu, link: URL?, inMainFrame: Bool, webView: WKWebView) {
        replaceOpenItem(in: menu, webKitItem: Self.webKitOpenLinkInNewWindowIdentifier,
                        url: link, kinds: LinkMenu.items(link: link, isPrivate: isPrivate),
                        inMainFrame: inMainFrame, webView: webView,
                        title: LinkMenu.title, identifier: Self.openLinkIdentifier)
    }

    /// The same for an image: WebKit's "Open Image in New Window" becomes
    /// Open Image in New Tab and New Window, as in Safari. Web images in
    /// the page itself only (a data: image, one inside a frame: WebKit's).
    func addOpenImageItems(to menu: NSMenu, image: URL?, inMainFrame: Bool, webView: WKWebView) {
        replaceOpenItem(in: menu, webKitItem: Self.webKitOpenImageInNewWindowIdentifier,
                        url: image, kinds: ImageMenu.items(image: image),
                        inMainFrame: inMainFrame, webView: webView,
                        title: ImageMenu.title, identifier: Self.openImageIdentifier)
    }

    private func replaceOpenItem(in menu: NSMenu, webKitItem: NSUserInterfaceItemIdentifier, url: URL?,
                                 kinds: [LinkMenu.Item], inMainFrame: Bool, webView: WKWebView,
                                 title: (LinkMenu.Item) -> String,
                                 identifier: (LinkMenu.Item) -> NSUserInterfaceItemIdentifier) {
        guard let url, !kinds.isEmpty, inMainFrame,
              let i = menu.items.firstIndex(where: { $0.identifier == webKitItem }),
              !menu.items.contains(where: { $0.identifier == identifier(.newTab) }) else { return }
        let page = tabs.first { $0.liveWebView === webView }?.committedURL
        menu.removeItem(at: i)
        for (n, kind) in kinds.enumerated() {
            let item = NSMenuItem(title: title(kind), action: #selector(openLinkFromMenu(_:)), keyEquivalent: "")
            item.identifier = identifier(kind)
            item.target = self
            item.representedObject = LinkMenuTarget(link: url, item: kind, page: page, webView: webView)
            if kind == .newPrivateWindow {
                // Safari's place for it: New Window while ⌥ is down.
                item.isAlternate = true
                item.keyEquivalentModifierMask = .option
            }
            menu.insertItem(item, at: i + n)
        }
    }

    @objc func openLinkFromMenu(_ sender: NSMenuItem) {
        guard let target = sender.representedObject as? LinkMenuTarget else { return }
        openLink(target)
    }

    func openLink(_ target: LinkMenuTarget) {
        switch target.item {
        case .newPrivateWindow:
            openInNewPrivateWindow(target.link)
        case .newWindow where isPrivate:
            // Every private window has its own store: a new one, as typed.
            openInNewPrivateWindow(target.link)
        case .newTab, .newWindow:
            // The page's own noopener window.open, as for ⌘-click: the same
            // request as a click (SameSite cookies), never a fresh browser
            // load. No Referer: the menu can't see the link's rel=noreferrer.
            guard let webView = target.webView, let tab = tabs.first(where: { $0.liveWebView === webView }),
                  tab.committedURL == target.page else { NSSound.beep(); return }
            PopupGate.userOpenedLink(now: ProcessInfo.processInfo.systemUptime, burst: &popupBurst)
            // New Tab: behind, unless the user switches to new tabs (Settings).
            let foreground = target.item == .newTab && Self.switchesToNewTabs
            reaskAsNewTab(target.link, foreground: foreground, noReferrer: true, newWindow: target.item == .newWindow,
                          in: tab, webView: webView) { NSSound.beep() }
        }
    }

    /// A new private window loading the link as if typed there (link
    /// tracking, HTTPS-only and the user@ question all apply); its own
    /// empty store, so nothing of this page's session goes with it.
    private func openInNewPrivateWindow(_ url: URL) {
        guard let app = NSApp.delegate as? AppDelegate else { NSSound.beep(); return }
        let wc = BrowserWindowController(initialURL: nil, mode: .private)
        app.show(wc)
        wc.open(url, typed: true)
    }
}
