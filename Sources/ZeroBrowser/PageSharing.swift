import AppKit
import BrowserCore
import WebKit

/// File ▸ Share… and the share button by the star, as in Safari: the
/// system's share menu (Messages, Mail, AirDrop, Notes, Reminders, Copy
/// Link…) for the page on screen. What's handed over is only the page's
/// address, as PageShare cleans it (no tracking IDs, no user:password);
/// nothing the page supplies goes along, and the page never learns it was
/// shared. (Messages and Mail may load the address themselves for a link
/// preview, as with any link pasted there.)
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
        let items: [Any] = [url]
        if let hook = sharePickerForTest, hook(items) { return }
        let picker = NSSharingServicePicker(items: items)
        // From the button when it's in the toolbar, otherwise under the address bar.
        let inToolbar = !shareButton.isHidden && shareButton.window === window && !shareButton.visibleRect.isEmpty
        let anchor: NSView = inToolbar ? shareButton : addressBarForShare
        picker.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
    }
}
