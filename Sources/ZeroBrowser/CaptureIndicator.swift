import AppKit
import BrowserCore
import WebKit

/// Camera and microphone in use: a mark on every capturing tab (so a
/// background tab can't listen unnoticed), a button in the address bar for
/// the current tab with Pause / Resume per device, Stop, and Stop and Don't
/// Allow; and "Stop Allowing" in Site Info. All drawn from WebKit's capture
/// state (`Tab.captureStatus`), so it shows what is really open.
extension BrowserWindowController {
    static func captureImage(_ status: MediaCaptureStatus, pointSize: CGFloat) -> NSImage? {
        guard let symbol = status.symbol else { return nil }
        let color: NSColor = status.isLive ? .systemRed : .secondaryLabelColor
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
            .applying(.init(paletteColors: [color]))
        return NSImage(systemSymbolName: symbol, accessibilityDescription: status.label)?.withSymbolConfiguration(config)
    }

    /// Puts the capture symbol before a tab's title, and says it in the tooltip.
    static func markCapture(_ b: NSButton, status: MediaCaptureStatus) {
        guard status.isCapturing, let image = captureImage(status, pointSize: 10) else { return }
        b.image = image
        b.imagePosition = .imageLeading
        b.toolTip = (b.toolTip.map { $0 + "\n" } ?? "") + status.label
        b.setAccessibilityLabel("\(b.accessibilityLabel() ?? b.title), \(status.label)")
    }

    func syncCaptureButton() {
        let status = current?.captureStatus ?? .idle
        captureButton.isHidden = !status.isCapturing
        guard status.isCapturing else { return }
        captureButton.image = Self.captureImage(status, pointSize: 13)
        captureButton.toolTip = "\(status.label). Click to pause or stop."
        captureButton.setAccessibilityLabel(status.label)
    }

    /// The menu under the address-bar button, for the current tab.
    func captureMenu() -> NSMenu {
        let menu = NSMenu()
        guard let tab = current else { return menu }
        let site = MediaSite.key(tab.committedURL)
        for item in tab.captureStatus.menu(site: site) {
            guard let action = item.action else { menu.addItem(.separator()); continue }
            let mi = CaptureMenuItem(title: item.title, action: #selector(captureMenuChose(_:)), keyEquivalent: "")
            mi.target = self
            mi.captureAction = action
            mi.tab = tab
            mi.site = site
            menu.addItem(mi)
        }
        return menu
    }

    @objc func showCaptureMenu(_ sender: Any?) {
        guard !captureButton.isHidden else { return }
        captureMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: captureButton.bounds.maxY + 4), in: captureButton)
    }

    @objc func captureMenuChose(_ sender: CaptureMenuItem) {
        guard let action = sender.captureAction, let tab = sender.tab, tabs.contains(where: { $0 === tab }) else { return }
        // The menu was built for one page: if the tab moved to another site
        // since, do nothing rather than act on the new one.
        guard MediaSite.key(tab.committedURL) == sender.site else { return }
        if action == .stopAndRevoke {
            stopAllowingMedia(onTop: sender.site)
            return
        }
        let t = tab.captureStatus.target(of: action)
        tab.setCapture(camera: t.camera, microphone: t.microphone)
    }

    /// Forgets every camera/microphone grant for frames on `top` in this
    /// window's set (normal windows share one; a private window has its own)
    /// and stops capture in every tab of that set showing `top`, so the
    /// site has to ask again.
    func stopAllowingMedia(onTop top: String) {
        guard !top.isEmpty else { return }
        siteInfoPopoverClose()
        exceptions.media.revoke(onTop: top)
        let windows = (NSApp.delegate as? AppDelegate)?.windows ?? [self]
        for wc in windows where wc.exceptions === exceptions {
            // Every live tab on the site, capturing or not: WebKit keeps its
            // own grants per page and hands a repeat getUserMedia from them
            // without asking us; stopping capture is what resets them.
            // Allow This Time grants too, asleep tabs included.
            for t in wc.tabs where MediaSite.key(t.committedURL) == top { t.pageMedia.revoke(onTop: top) }
            for t in wc.tabs where t.liveWebView != nil && MediaSite.key(t.committedURL) == top {
                t.setCapture(camera: CaptureState.none, microphone: CaptureState.none)
            }
        }
        syncChrome()
    }
}

final class CaptureMenuItem: NSMenuItem {
    var captureAction: MediaCaptureStatus.Action?
    weak var tab: Tab?
    var site = ""
}
