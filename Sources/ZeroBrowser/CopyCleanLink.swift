import AppKit
import BrowserCore
import WebKit

/// "Copy Link Without Tracking" in a link's context menu, right after Copy
/// Link, only when the link carries something to take out (click IDs,
/// share IDs, a platform's click-logging redirect). Firefox shows its
/// equivalent on every link, where users click it by mistake; here the
/// item's presence tells you the link is tracked.
extension BrowserWindowController {
    static let copyLinkIdentifier = NSUserInterfaceItemIdentifier("WKMenuItemIdentifierCopyLink")
    static let copyCleanLinkIdentifier = NSUserInterfaceItemIdentifier("zsCopyLinkWithoutTracking")

    /// The context menu WebKit is about to show (WebKit SPI:
    /// WKUIDelegatePrivate). Called for every right-click on a page; any
    /// failure leaves WebKit's menu as it was.
    @objc(_webView:getContextMenuFromProposedMenu:forElement:userInfo:completionHandler:)
    func pageContextMenu(_ webView: WKWebView, proposedMenu menu: NSMenu, forElement element: AnyObject?,
                         userInfo: AnyObject?, completionHandler: @escaping (NSMenu?) -> Void) {
        let link = Self.linkURL(of: element)
        let inMainFrame = Self.isInMainFrame(element)
        addOpenLinkItems(to: menu, link: link, inMainFrame: inMainFrame, webView: webView)
        addOpenImageItems(to: menu, image: Self.hitTestURL(of: element, "absoluteImageURL"), inMainFrame: inMainFrame, webView: webView)
        Self.addCopyWithoutTracking(to: menu, link: link, target: self)
        addHideItemsItem(to: menu, webView: webView, inMainFrame: inMainFrame)
        // Selected text: our search in place of the system's (SelectionSearchUI).
        replaceSelectionSearch(in: menu, webView: webView, element: element) { [weak self] menu in
            self?.contextMenuForTest?(menu)
            completionHandler(menu)
        }
    }

    /// The link under the pointer: `_WKContextMenuElementInfo.hitTestResult.absoluteLinkURL`.
    static func linkURL(of element: AnyObject?) -> URL? { hitTestURL(of: element, "absoluteLinkURL") }

    /// A URL from the hit test (`absoluteLinkURL`, `absoluteImageURL`), nil
    /// when this WebKit doesn't have it.
    static func hitTestURL(of element: AnyObject?, _ key: String) -> URL? {
        guard let element = element as? NSObject, element.responds(to: NSSelectorFromString("hitTestResult")),
              let hit = element.value(forKey: "hitTestResult") as? NSObject,
              hit.responds(to: NSSelectorFromString(key)) else { return nil }
        return hit.value(forKey: key) as? URL
    }

    /// Whether the right-click was in the page's main frame
    /// (`hitTestResult.frameInfo.isMainFrame`). False when WebKit can't say.
    static func isInMainFrame(_ element: AnyObject?) -> Bool {
        guard let element = element as? NSObject, element.responds(to: NSSelectorFromString("hitTestResult")),
              let hit = element.value(forKey: "hitTestResult") as? NSObject,
              hit.responds(to: NSSelectorFromString("frameInfo")),
              let frame = hit.value(forKey: "frameInfo") as? WKFrameInfo else { return false }
        return frame.isMainFrame
    }

    /// Inserts the item after Copy Link when `link` has tracking to remove.
    /// The cleaned address is computed here, once; the item carries it.
    static func addCopyWithoutTracking(to menu: NSMenu, link: URL?, target: AnyObject) {
        guard let link, let clean = LinkTracking.linkToCopy(link),
              let i = menu.items.firstIndex(where: { $0.identifier == copyLinkIdentifier }),
              !menu.items.contains(where: { $0.identifier == copyCleanLinkIdentifier }) else { return }
        let item = NSMenuItem(title: "Copy Link Without Tracking", action: #selector(copyLinkWithoutTracking(_:)), keyEquivalent: "")
        item.identifier = copyCleanLinkIdentifier
        item.target = target
        item.representedObject = clean
        item.toolTip = clean.absoluteString
        menu.insertItem(item, at: i + 1)
    }

    @objc func copyLinkWithoutTracking(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        Self.writeLink(url, to: copyPasteboardForTest ?? .general)
    }

    /// Like Copy Link: the address as a URL and as text, nothing else.
    static func writeLink(_ url: URL, to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        pasteboard.writeObjects([url as NSURL])
        pasteboard.setString(url.absoluteString, forType: .string)
    }
}
