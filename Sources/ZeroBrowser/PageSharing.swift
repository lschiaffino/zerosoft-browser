import AppKit
import BrowserCore
import WebKit

/// File ▸ Share… and the share button by the star, as in Safari: the
/// system's share menu (Messages, Mail, AirDrop, Notes, Reminders, Copy
/// Link…) for the page on screen. What's handed over is only the page's
/// address, as PageShare cleans it (no tracking IDs, no user:password),
/// with a finished link preview: the page's title as the tab shows it,
/// cleaned and capped (the site's name when there's none), and a plain
/// globe. Nothing else the page supplies goes along, and the page never
/// learns it was shared. (Once a service is picked it may still load the
/// link itself, as with any link pasted into it; what this stops is the
/// menu loading it just by opening.)
///
/// The preview is why the item is an `NSPreviewRepresentingActivityItem`
/// rather than the bare URL: handed a bare URL, the system loads the page
/// itself to draw one the moment the menu opens, before anything is picked
/// (measured: the page again, then /apple-touch-icon-precomposed.png,
/// /apple-touch-icon.png and /favicon.ico). That load runs outside the
/// browser, so none of our blocking applies, a private window's page is
/// fetched by the system anyway, and a one-time link (a sign-in or password
/// reset link) can be spent by merely opening the menu.
extension BrowserWindowController {
    /// The address File ▸ Share… would hand over: the page on screen (the
    /// committed one while a new load is in flight), nil on the start page,
    /// a crashed or hung tab, a non-web page, or with a sheet up.
    var shareableURL: URL? {
        guard let tab = current, !tab.showsStartPage, tab.crashNotice == nil, !tab.unresponsive.isUnresponsive,
              window?.attachedSheet == nil else { return nil }
        let url: URL?
        if let wv = tab.liveWebView {
            url = wv.isLoading ? tab.committedURL : wv.url
        } else {
            url = tab.url
        }
        return PageShare.address(for: url)
    }

    /// The share button: shown on web pages, its tool tip saying when the
    /// link goes out cleaner than the address bar shows it.
    func syncShareButton() {
        guard let tab = current, !tab.showsStartPage else { shareButton.isHidden = true; return }
        let page = tab.liveWebView.map { $0.isLoading ? tab.committedURL : $0.url } ?? tab.url
        let shared = PageShare.address(for: page)
        shareButton.isHidden = shared == nil
        // Greyed out where File ▸ Share… is (a crashed or frozen tab, a sheet up).
        shareButton.isEnabled = shareableURL != nil
        shareButton.toolTip = PageShare.removesSomething(from: page) ? "Share (the link leaves cleaned: no tracking IDs or sign-in)" : "Share"
    }

    @objc func sharePage(_ sender: Any?) {
        guard let url = shareableURL, let window, window.isVisible else { NSSound.beep(); return }
        let wv = current?.liveWebView
        let title = PageShare.previewTitle(wv?.title ?? current?.title, titleURL: wv?.url ?? current?.url, for: url)
        let item = NSPreviewRepresentingActivityItem(item: url as NSURL, title: title, image: nil, icon: .sharePreviewIcon)
        let items: [Any] = [item]
        if let hook = sharePickerForTest, hook(items) { return }
        let picker = NSSharingServicePicker(items: items)
        // From the button when it's in the toolbar, otherwise under the address bar.
        let inToolbar = !shareButton.isHidden && shareButton.window === window && !shareButton.visibleRect.isEmpty
        let anchor: NSView = inToolbar ? shareButton : addressBarForShare
        picker.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
    }
}

extension NSImage {
    /// The share preview's icon: a plain globe, never the site's own (which
    /// the system would go and fetch).
    static let sharePreviewIcon: NSImage = {
        let image = NSImage(systemSymbolName: "globe", accessibilityDescription: "Web page") ?? NSImage()
        return image.withSymbolConfiguration(.init(pointSize: 32, weight: .regular)) ?? image
    }()
}
