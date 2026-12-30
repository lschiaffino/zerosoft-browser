import AppKit
import BrowserCore

/// Native bar over the top of a tab whose site's name imitates a well-known
/// one (`аpple.com`, `paypa1.com`, `paypal.com.account-check.xyz`): "This
/// site's name looks like paypal.com", with "Go to paypal.com" and "Ignore".
/// The page can't draw over it, cover it or click it. Chrome shows a
/// similar warning; ours is computed on the device (`Lookalike`), nothing is
/// looked up online.
final class LookalikeBar: NSView {
    let titleLabel = NSTextField(labelWithString: "")
    let detailLabel = NSTextField(wrappingLabelWithString: "")
    let goButton = NSButton(title: "", target: nil, action: nil)
    let ignoreButton = NSButton(title: "Ignore", target: nil, action: nil)
    /// The host the bar is about.
    private(set) var host = ""
    /// The real site's address, when known.
    private(set) var site: String?

    override init(frame: NSRect) {
        super.init(frame: frame)
        let icon = NSImageView(image: NSImage(systemSymbolName: "exclamationmark.shield.fill", accessibilityDescription: nil)!)
        icon.symbolConfiguration = .init(pointSize: 18, weight: .regular)
        icon.contentTintColor = .systemOrange
        icon.setContentHuggingPriority(.required, for: .horizontal)
        icon.setAccessibilityElement(false)
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingMiddle
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        detailLabel.font = .systemFont(ofSize: 12)
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let texts = NSStackView(views: [titleLabel, detailLabel])
        texts.orientation = .vertical
        texts.alignment = .leading
        texts.spacing = 2
        for b in [goButton, ignoreButton] {
            b.bezelStyle = .rounded
            b.controlSize = .regular
            b.setContentHuggingPriority(.required, for: .horizontal)
            b.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        // No key equivalents: Return typed in the address bar or the page
        // must never answer the warning.
        let row = NSStackView(views: [icon, texts, goButton, ignoreButton])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 10
        row.setCustomSpacing(16, after: texts)
        row.edgeInsets = NSEdgeInsets(top: 10, left: 14, bottom: 10, right: 14)
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        let line = NSBox()
        line.boxType = .separator
        line.translatesAutoresizingMaskIntoConstraints = false
        addSubview(line)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor),
            row.bottomAnchor.constraint(equalTo: line.topAnchor),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            line.leadingAnchor.constraint(equalTo: leadingAnchor),
            line.trailingAnchor.constraint(equalTo: trailingAnchor),
            line.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        setAccessibilityRole(.group)
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(_ match: Lookalike.Match, host: String) {
        self.host = host
        site = match.site
        titleLabel.stringValue = Lookalike.title(match)
        detailLabel.stringValue = Lookalike.detail(match, shownHost: HostDisplay.displayHost(host))
        goButton.title = match.site.map { "Go to \($0)" } ?? ""
        goButton.isHidden = match.site == nil
        setAccessibilityLabel(titleLabel.stringValue)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
    }

    // Clicks never fall through to the page under it.
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) ?? (frame.contains(point) ? self : nil) }
}

extension BrowserWindowController {
    /// Shows the lookalike warning for the current tab's committed page,
    /// unless the user ignored that host in this window or another bar
    /// (unresponsive page) or the crash panel is up.
    func syncLookalikeBar() {
        let wasShown = lookalikeBar.superview != nil
        let oldHost = lookalikeBar.host
        lookalikeBar.removeFromSuperview() // (drops the page's pin to its bottom)
        // Back at the top; only while that web view is still in the window
        // (activating a constraint to a removed view throws).
        if let c = webTopConstraint, (c.firstItem as? NSView)?.superview === webContainer { c.isActive = true }
        guard let tab = current, tab.crashNotice == nil, let wv = tab.liveWebView, wv.superview === webContainer,
              unresponsiveBar.superview == nil,
              let url = tab.committedURL, case let host = SiteSecurity.displayHost(for: url),
              !ignoredLookalikes.contains(host),
              // blob: pages count as the site that made them.
              let match = Lookalike.match(url: url) else { return }
        lookalikeBar.show(match, host: host)
        lookalikeBar.goButton.target = self
        lookalikeBar.goButton.action = #selector(goToRealSite(_:))
        lookalikeBar.ignoreButton.target = self
        lookalikeBar.ignoreButton.action = #selector(ignoreLookalike(_:))
        lookalikeBar.translatesAutoresizingMaskIntoConstraints = false
        webContainer.addSubview(lookalikeBar, positioned: .above, relativeTo: nil)
        NSLayoutConstraint.activate([
            lookalikeBar.topAnchor.constraint(equalTo: webContainer.topAnchor),
            lookalikeBar.leadingAnchor.constraint(equalTo: webContainer.leadingAnchor),
            lookalikeBar.trailingAnchor.constraint(equalTo: webContainer.trailingAnchor),
        ])
        // The page starts under the bar, as with Chrome's infobars: nothing
        // of it (a header, a Sign in button) is hidden or unclickable.
        if let top = webTopConstraint, top.firstItem === wv {
            top.isActive = false
            wv.topAnchor.constraint(equalTo: lookalikeBar.bottomAnchor).isActive = true
        }
        if !wasShown || oldHost != host {
            NSAccessibility.post(element: lookalikeBar, notification: .announcementRequested,
                                 userInfo: [.announcement: lookalikeBar.titleLabel.stringValue,
                                            .priority: NSAccessibilityPriorityLevel.high.rawValue])
        }
    }

    /// Opens the real site in this tab, as if the user had typed it.
    @objc func goToRealSite(_ sender: Any?) {
        guard let site = lookalikeBar.site, let url = URL(string: "https://\(site)/") else { return }
        if let hook = openRealSiteForTest { hook(url); return }
        open(url, typed: true)
    }

    /// Hides the warning for this host in this window until it closes.
    @objc func ignoreLookalike(_ sender: Any?) {
        guard !lookalikeBar.host.isEmpty else { return }
        ignoredLookalikes.insert(lookalikeBar.host)
        syncLookalikeBar()
    }
}
