import AppKit
import BrowserCore
import WebKit

extension BrowserWindowController {
    /// WebKit SPI on `WKWebpagePreferences`: the Auto-Play policy of the
    /// document a navigation loads (Safari's per-site Auto-Play). Bound to
    /// that document, as content blockers are. Without it, the web view's
    /// configuration (media with sound waits for a click) applies to every
    /// page and Site Info offers no choice.
    static let autoplaySetter = NSSelectorFromString("_setAutoplayPolicy:")
    static var canSetAutoplay: Bool { WKWebpagePreferences().responds(to: autoplaySetter) }

    static func setAutoplay(_ policy: AutoplayPolicy, in preferences: WKWebpagePreferences) {
        guard preferences.responds(to: autoplaySetter) else { return }
        typealias Setter = @convention(c) (AnyObject, Selector, Int) -> Void
        let imp = preferences.method(for: autoplaySetter)
        unsafeBitCast(imp, to: Setter.self)(preferences, autoplaySetter, policy.webKitValue)
    }

    /// What Site Info shows for the tab's page: the site's choice, or nil
    /// when the page has no site (start page, local file) or WebKit lacks the SPI.
    func autoplayChoice(for tab: Tab) -> AutoplayPolicy? {
        guard Self.canSetAutoplay, AutoplayExceptions.site(tab.committedURL) != nil else { return nil }
        return exceptions.autoplay.policy(forPage: tab.committedURL)
    }

    /// The address bar's Auto-Play button: shown while the page in front
    /// had media stopped (a web page with a site, and the SPI there to
    /// change it), like Safari's. A click opens Site Info at its menu.
    func syncAutoplayButton() {
        guard let tab = current, tab.autoplayNotice.stopped, autoplayChoice(for: tab) != nil else {
            autoplayButton.isHidden = true
            return
        }
        autoplayButton.isHidden = false
        autoplayButton.toolTip = tab.autoplayNotice.summary
        autoplayButton.setAccessibilityLabel(tab.autoplayNotice.label)
        autoplayButton.setAccessibilityHelp(AutoplayNotice.help)
    }

    /// WebKit SPI (`WKUIDelegatePrivate`): the page's media autoplay
    /// events. Only "prevented" is used, with its has-audio flag; the
    /// event carries no address and nothing is kept past the page.
    @objc(_webView:handleAutoplayEvent:withFlags:)
    func handleAutoplayEvent(_ webView: WKWebView, event: Int, flags: UInt) {
        guard let tab = tabs.first(where: { $0.liveWebView === webView }),
              tab.autoplayNotice.handle(event: event, flags: flags) else { return }
        if tab === current { syncAutoplayButton() }
    }

    /// Site Info's Auto-Play menu: sets the choice for the site of `page`,
    /// the page Site Info opened for (not wherever the tab is by the time
    /// the user picks), in this window's set. Like Safari, it applies from
    /// the site's next page load; a page already playing keeps playing
    /// (mute the tab to silence it now), and nothing reloads under the user.
    func setAutoplay(_ policy: AutoplayPolicy, forPage page: URL?) {
        guard exceptions.autoplay.set(policy, forPage: page) else { return }
        NotificationCenter.default.post(name: SiteInfo.exceptionsChanged, object: nil)
    }
}

extension SiteInfo {
    /// "Auto-Play" and a pop-up button with the three choices. The note
    /// under it says when a change takes effect.
    static func autoplayRows(_ current: AutoplayPolicy, onChange: @escaping (AutoplayPolicy) -> Void) -> NSView {
        let label = NSTextField(labelWithString: "Auto-Play:")
        label.font = .systemFont(ofSize: 12)
        let icon = NSImageView(image: NSImage(systemSymbolName: "play.rectangle", accessibilityDescription: nil) ?? NSImage())
        icon.contentTintColor = .secondaryLabelColor
        icon.setAccessibilityElement(false)
        let popup = AutoplayPopUp(current: current, onChange: onChange)
        let row = NSStackView(views: [icon, label, popup])
        row.spacing = 6
        let note = NSTextField(wrappingLabelWithString: "Applies the next time a page of this site loads, with the frames in it.")
        note.font = .systemFont(ofSize: 11)
        note.textColor = .secondaryLabelColor
        note.preferredMaxLayoutWidth = 300
        let stack = NSStackView(views: [row, note])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 2
        return stack
    }
}

/// The Auto-Play pop-up button; calls back with the chosen policy.
final class AutoplayPopUp: NSPopUpButton {
    private let onChange: (AutoplayPolicy) -> Void

    init(current: AutoplayPolicy, onChange: @escaping (AutoplayPolicy) -> Void) {
        self.onChange = onChange
        super.init(frame: .zero, pullsDown: false)
        controlSize = .small
        font = .systemFont(ofSize: 11)
        for policy in AutoplayPolicy.allCases {
            addItem(withTitle: policy.title)
            lastItem?.tag = policy.rawValue
        }
        selectItem(withTag: current.rawValue)
        target = self
        action = #selector(changed)
        setAccessibilityIdentifier("autoplayPolicy")
        setAccessibilityLabel("Auto-Play")
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Chooses a policy as the menu would (tests and the menu share it).
    func choose(_ policy: AutoplayPolicy) {
        selectItem(withTag: policy.rawValue)
        changed()
    }

    @objc private func changed() {
        guard let policy = AutoplayPolicy(rawValue: selectedTag()) else { return }
        onChange(policy)
    }
}
