import AppKit
import BrowserCore
import SecurityInterface
import WebKit

/// The lock / "Not Secure" button at the start of the address bar and the
/// popover it opens (connection, certificate, HTTPS-only exception).
enum SiteInfo {
    static let exceptionsChanged = Notification.Name("ZeroBrowser.httpExceptionsChanged")

    /// Built-in blocking on the page: what it stopped, or that it is off.
    struct Blocking: Equatable {
        let blocked: Int
        /// The page on screen loaded with blocking off.
        let off: Bool
        /// The site is excepted now (may differ until the page reloads).
        let siteOff: Bool
        let isPrivate: Bool
        /// Tracking parameters taken out of this page's address.
        var stripped: [String] = []
    }

    /// Judged only from the committed page (what is on screen), and hidden
    /// while a navigation to another host is in flight, so a page can't put
    /// its own lock next to another site's address.
    static func security(of tab: Tab, httpExceptions: Set<String>) -> SiteSecurity {
        guard !tab.showsStartPage, let live = tab.liveWebView, let committed = tab.committedURL else { return .none }
        if SiteSecurity.displayHost(for: live.url) != SiteSecurity.displayHost(for: committed) { return .none }
        return SiteSecurity.classify(url: committed, hasOnlySecureContent: live.hasOnlySecureContent,
                                     httpExceptions: httpExceptions)
    }

    static func configure(_ button: NSButton, for state: SiteSecurity) {
        guard let symbol = state.symbol else { button.isHidden = true; return }
        button.isHidden = false
        let img = NSImage(systemSymbolName: symbol, accessibilityDescription: state.badge ?? "Site information")
        button.image = img
        button.title = state.badge ?? ""
        button.imagePosition = state.badge == nil ? .imageOnly : .imageLeading
        button.contentTintColor = state.isWarning ? .systemRed : .secondaryLabelColor
        button.toolTip = state.accessibilityLabel
        button.setAccessibilityLabel(state.accessibilityLabel)
    }

    /// Popover content. `onRevoke` is offered only for an HTTPS-only exception.
    /// `mediaAllowed`: camera/microphone grants for frames on this page's
    /// site; when not empty, a row says so with `onStopMedia` ("Stop Allowing").
    /// `siteDataStore`: the window's website data store; when given (and the
    /// page is http(s)), a row says what the site keeps there and offers
    /// `onClearSiteData(siteName)` (the site the confirmation names and clears).
    /// `mediaThisPage` / `locationThisPage`: Allow This Time grants for the tab's page.
    static func popover(for tab: Tab, httpExceptions: Set<String>, mediaAllowed: Set<MediaDevice> = [],
                        mediaThisPage: Set<MediaDevice> = [],
                        onStopMedia: @escaping () -> Void = {},
                        locationAllowed: Bool = false, locationThisPage: Bool = false,
                        onStopLocation: @escaping () -> Void = {},
                        siteDataStore: WKWebsiteDataStore? = nil,
                        onClearSiteData: @escaping (String) -> Void = { _ in },
                        blocking: Blocking? = nil,
                        onToggleBlocking: @escaping () -> Void = {},
                        autoplay: AutoplayPolicy? = nil,
                        onAutoplay: @escaping (AutoplayPolicy) -> Void = { _ in },
                        onRevoke: @escaping (String) -> Void) -> NSPopover {
        let state = security(of: tab, httpExceptions: httpExceptions)
        let host = SiteSecurity.displayHost(for: tab.committedURL)
        let vc = NSViewController()

        let icon = NSImageView()
        if let s = state.symbol { icon.image = NSImage(systemSymbolName: s, accessibilityDescription: state.accessibilityLabel) }
        icon.contentTintColor = state.isWarning ? .systemRed : .secondaryLabelColor
        icon.symbolConfiguration = .init(pointSize: 18, weight: .regular)
        let headline = NSTextField(wrappingLabelWithString: state.headline(host: HostDisplay.displayHost(host)))
        headline.font = .boldSystemFont(ofSize: 13)
        headline.preferredMaxLayoutWidth = 270
        let top = NSStackView(views: [icon, headline])
        top.spacing = 8

        let detail = NSTextField(wrappingLabelWithString: state.detail(host: HostDisplay.displayHost(host)))
        detail.textColor = .secondaryLabelColor
        detail.font = .systemFont(ofSize: 12)
        detail.preferredMaxLayoutWidth = 300

        var rows: [NSView] = [top, detail]
        if case .secure = state, let trust = tab.liveWebView?.serverTrust {
            let chain = (SecTrustCopyCertificateChain(trust) as? [SecCertificate]) ?? []
            if let leaf = chain.first {
                let subject = SecCertificateCopySubjectSummary(leaf) as String? ?? host
                let issuer = chain.count > 1 ? (SecCertificateCopySubjectSummary(chain[1]) as String? ?? "") : ""
                let cert = NSTextField(wrappingLabelWithString: issuer.isEmpty ? "Certificate: \(subject)" : "Certificate: \(subject), issued by \(issuer)")
                cert.font = .systemFont(ofSize: 11)
                cert.textColor = .secondaryLabelColor
                cert.preferredMaxLayoutWidth = 300
                rows.append(cert)
                let browserWindow = tab.liveWebView?.window
                let show = ActionButton(title: "Show Certificate") { [weak browserWindow, weak vc] in
                    // On the browser window: the transient popover would close under its own sheet.
                    vc?.view.window?.close()
                    guard let window = browserWindow else { return }
                    SFCertificateTrustPanel.shared().beginSheet(for: window, modalDelegate: nil, didEnd: nil,
                                                                 contextInfo: nil, trust: trust, message: host)
                }
                rows.append(show)
            }
        }
        if case .notSecure(true) = state {
            rows.append(ActionButton(title: "Stop Allowing HTTP for This Site") { onRevoke(host) })
        }
        if let text = MediaPermissionPolicy.allowedNote(remembered: mediaAllowed, thisPage: mediaThisPage, isPrivate: tab.isPrivate) {
            let all = mediaAllowed.union(mediaThisPage)
            let kind = MediaRequestKind(all)
            let note = NSTextField(wrappingLabelWithString: text)
            note.font = .systemFont(ofSize: 12)
            note.preferredMaxLayoutWidth = 300
            let icon = NSImageView(image: NSImage(systemSymbolName: all.contains(.camera) ? "video" : "mic",
                                                  accessibilityDescription: nil) ?? NSImage())
            icon.contentTintColor = .secondaryLabelColor
            let row = NSStackView(views: [icon, note])
            row.spacing = 6
            rows.append(row)
            rows.append(ActionButton(title: "Stop Allowing \(kind.label.contains("and") ? "Camera and Microphone" : kind.label == "camera" ? "Camera" : "Microphone")") {
                onStopMedia()
            })
        }
        if let text = LocationPermissionPolicy.allowedNote(remembered: locationAllowed, thisPage: locationThisPage, isPrivate: tab.isPrivate) {
            let note = NSTextField(wrappingLabelWithString: text)
            note.font = .systemFont(ofSize: 12)
            note.preferredMaxLayoutWidth = 300
            let icon = NSImageView(image: NSImage(systemSymbolName: "location", accessibilityDescription: nil) ?? NSImage())
            icon.contentTintColor = .secondaryLabelColor
            let row = NSStackView(views: [icon, note])
            row.spacing = 6
            rows.append(row)
            // WebKit keeps a page's grant while it lives: the site's pages reload.
            rows.append(ActionButton(title: "Stop Allowing Location") { onStopLocation() })
        }

        if let blocking {
            rows.append(blockingRows(blocking, onToggle: onToggleBlocking))
        }

        if let autoplay {
            rows.append(autoplayRows(autoplay, onChange: onAutoplay))
        }

        if let store = siteDataStore, SiteData.canClear(url: tab.committedURL), !host.isEmpty {
            rows.append(siteDataRows(host: host, store: store, isPrivate: tab.isPrivate, onClear: onClearSiteData))
        }

        let stack = NSStackView(views: rows)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
        stack.widthAnchor.constraint(equalToConstant: 328).isActive = true
        vc.view = stack

        let pop = NSPopover()
        pop.behavior = .transient
        pop.contentViewController = vc
        return pop
    }
}

extension SiteInfo {
    /// "Cookies and stored data stored on this Mac." and the Clear button,
    /// filled in once the store answers (enabled only if there is data).
    static func siteDataRows(host: String, store: WKWebsiteDataStore, isPrivate: Bool,
                             onClear: @escaping (String) -> Void) -> NSView {
        let note = NSTextField(wrappingLabelWithString: "Checking cookies and site data…")
        note.font = .systemFont(ofSize: 12)
        note.textColor = .secondaryLabelColor
        note.preferredMaxLayoutWidth = 280
        note.setAccessibilityIdentifier("siteDataSummary")
        let icon = NSImageView(image: NSImage(systemSymbolName: "tray.full", accessibilityDescription: nil) ?? NSImage())
        icon.contentTintColor = .secondaryLabelColor
        let row = NSStackView(views: [icon, note])
        row.spacing = 6
        var siteName = host
        let button = ActionButton(title: "Clear Cookies and Site Data…") { onClear(siteName) }
        button.isEnabled = false
        button.setAccessibilityIdentifier("clearSiteData")
        SiteDataManager.records(forHost: host, in: store) { records, name in
            siteName = name
            let types = records.reduce(into: Set<String>()) { $0.formUnion($1.dataTypes) }
            note.stringValue = SiteData.summary(types: types, isPrivate: isPrivate)
            button.isEnabled = !SiteData.kinds(ofTypes: types).isEmpty
            button.toolTip = "Removes what \(name) stored \(isPrivate ? "in this private window" : "in this browser") and signs you out of it."
        }
        let box = NSStackView(views: [row, button])
        box.orientation = .vertical
        box.alignment = .leading
        box.spacing = 6
        return box
    }
}

extension SiteInfo {
    /// "N trackers and ads blocked on this page." (or "Blocking is off…")
    /// and the button that turns it off or back on for the site.
    static func blockingRows(_ blocking: Blocking, onToggle: @escaping () -> Void) -> NSView {
        let note = NSTextField(wrappingLabelWithString: BlockingStatus.summary(blocked: blocking.blocked, off: blocking.off,
                                                                               siteOff: blocking.siteOff, isPrivate: blocking.isPrivate))
        note.font = .systemFont(ofSize: 12)
        note.preferredMaxLayoutWidth = 280
        note.setAccessibilityIdentifier("blockingSummary")
        let icon = NSImageView(image: NSImage(systemSymbolName: blocking.off ? "shield.slash" : "shield.lefthalf.filled",
                                              accessibilityDescription: nil) ?? NSImage())
        icon.contentTintColor = .secondaryLabelColor
        let row = NSStackView(views: [icon, note])
        row.spacing = 6
        let button = ActionButton(title: BlockingStatus.toggleTitle(off: blocking.off), handler: onToggle)
        button.toolTip = BlockingStatus.toggleToolTip(off: blocking.off)
        button.setAccessibilityIdentifier("toggleBlocking")
        var views: [NSView] = [row]
        if let text = LinkTracking.summary(removed: blocking.stripped) {
            let line = NSTextField(wrappingLabelWithString: text)
            line.font = .systemFont(ofSize: 12)
            line.textColor = .secondaryLabelColor
            line.preferredMaxLayoutWidth = 280
            line.setAccessibilityIdentifier("linkTrackingSummary")
            let icon = NSImageView(image: NSImage(systemSymbolName: "link", accessibilityDescription: nil) ?? NSImage())
            icon.contentTintColor = .secondaryLabelColor
            let strippedRow = NSStackView(views: [icon, line])
            strippedRow.spacing = 6
            views.append(strippedRow)
        }
        views.append(button)
        let box = NSStackView(views: views)
        box.orientation = .vertical
        box.alignment = .leading
        box.spacing = 6
        return box
    }
}

/// NSButton with a closure action.
final class ActionButton: NSButton {
    private var handler: () -> Void = {}
    convenience init(title: String, handler: @escaping () -> Void) {
        self.init(title: title, target: nil, action: nil)
        self.handler = handler
        target = self
        action = #selector(fire)
        bezelStyle = .rounded
        controlSize = .small
    }
    /// Replaces the action (for a closure that needs the button itself).
    func onPress(_ handler: @escaping () -> Void) { self.handler = handler }
    @objc private func fire() { handler() }
}
