import AppKit
import BrowserCore
import WebKit

/// The notice over a full-screen page: which site it is and how to leave.
/// A child window of WebKit's full-screen window (so it follows it to its
/// Space), that clicks pass through, fading after `PageFullscreen.noticeSeconds`.
final class FullscreenNotice {
    private var panel: NSPanel?
    private var hideWork: DispatchWorkItem?
    /// Test aid: what the notice says while it is up, nil when it isn't.
    private(set) var shownText: (title: String, detail: String)?
    var panelForTest: NSPanel? { panel }

    func show(over window: NSWindow, title: String) {
        hide()
        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingMiddle
        let detail = NSTextField(labelWithString: PageFullscreen.noticeDetail)
        detail.font = .systemFont(ofSize: 13)
        detail.textColor = .secondaryLabelColor
        let stack = NSStackView(views: [titleLabel, detail])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 2
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 20, bottom: 12, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let effect = NSVisualEffectView()
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 12
        effect.layer?.masksToBounds = true
        effect.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            stack.topAnchor.constraint(equalTo: effect.topAnchor),
            stack.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
        ])
        // Long hosts are cut in the middle, never wider than half the screen.
        titleLabel.widthAnchor.constraint(lessThanOrEqualToConstant: max(240, window.frame.width / 2)).isActive = true
        let size = stack.fittingSize

        let p = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.isReleasedWhenClosed = false
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.ignoresMouseEvents = true
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.fullScreenAuxiliary, .transient, .ignoresCycle]
        p.contentView = effect
        p.appearance = NSAppearance(named: .vibrantDark)
        let f = window.frame
        p.setFrameOrigin(NSPoint(x: f.midX - size.width / 2, y: f.maxY - size.height - 40))
        p.setAccessibilityElement(false)
        window.addChildWindow(p, ordered: .above)
        panel = p
        shownText = (title, PageFullscreen.noticeDetail)
        // VoiceOver hears it too: the page may look like anything.
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: "\(title). \(PageFullscreen.noticeDetail).",
                                        .priority: NSAccessibilityPriorityLevel.high.rawValue])
        let work = DispatchWorkItem { [weak self] in self?.fadeOut() }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + PageFullscreen.noticeSeconds, execute: work)
    }

    private func fadeOut() {
        guard let p = panel else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.4
            p.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            if self?.panel === p { self?.hide() }
        })
    }

    func hide() {
        hideWork?.cancel()
        hideWork = nil
        if let p = panel {
            p.parent?.removeChildWindow(p)
            p.orderOut(nil)
        }
        panel = nil
        shownText = nil
    }
}

extension BrowserWindowController {
    /// The page went full screen (notice over WebKit's window) or left it.
    func pageFullscreenChanged(_ tab: Tab) {
        guard let wv = tab.liveWebView else { return fullscreenNotice.hide() }
        switch wv.fullscreenState {
        case .inFullscreen:
            guard tab === current, let fsWindow = wv.window, fsWindow !== window else { return }
            fullscreenNotice.show(over: fsWindow, title: PageFullscreen.noticeTitle(pageURL: wv.url))
        case .enteringFullscreen:
            break
        case .exitingFullscreen:
            fullscreenNotice.hide()
        default:
            fullscreenNotice.hide()
            // WebKit puts the page back where it was, except when the exit
            // ends late (the page was blocked in a dialog): then the web view
            // is left in no window. The tab in front gets it back.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self, weak tab] in
                guard let self, let tab, tab === self.current, !tab.isFullscreen,
                      let wv = tab.liveWebView, wv.superview == nil else { return }
                self.select(tab, fullscreenExited: true)
            }
        }
    }

    /// The browser window and tab whose page is full screen in `window`
    /// (WebKit's own window, not ours).
    static func owner(ofFullscreenWindow window: NSWindow?) -> (BrowserWindowController, Tab)? {
        guard let window, let app = NSApp.delegate as? AppDelegate else { return nil }
        for wc in app.windows where wc.window !== window {
            if let tab = wc.current, tab.isFullscreen, tab.liveWebView?.window === window { return (wc, tab) }
        }
        return nil
    }

    /// The main menu's enabled-or-not item for a key press, if any.
    static func menuItem(for event: NSEvent, in menu: NSMenu?) -> NSMenuItem? {
        guard let menu, let chars = event.charactersIgnoringModifiers else { return nil }
        let mods = shortcutMods(event.modifierFlags)
        for item in menu.items {
            if let sub = item.submenu, let found = menuItem(for: event, in: sub) { return found }
            if !item.isHidden, item.action != nil,
               MenuShortcut.matches(keyEquivalent: item.keyEquivalent, mask: shortcutMods(item.keyEquivalentModifierMask),
                                    chars: chars, mods: mods) { return item }
        }
        return nil
    }

    static func shortcutMods(_ flags: NSEvent.ModifierFlags) -> ShortcutMods {
        var m: ShortcutMods = []
        if flags.contains(.command) { m.insert(.command) }
        if flags.contains(.shift) { m.insert(.shift) }
        if flags.contains(.option) { m.insert(.option) }
        if flags.contains(.control) { m.insert(.control) }
        return m
    }

    /// A key press while a page of this window is full screen. Browser
    /// shortcuts (⌘W, ⌘T, ⌘L, ⌘1…9, ⌃Tab, ⌃⌘F…) leave full screen, then do
    /// what they say, as in Chrome; typing, the clipboard and Esc stay with
    /// the page and WebKit. True if handled.
    static func handleKeyInPageFullscreen(_ event: NSEvent, in wc: BrowserWindowController, tab: Tab) -> Bool {
        let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let tabKey = (mods == .command && TabNavigation.digit(forKeyCode: event.keyCode) != nil)
            || (event.keyCode == 48 && (mods == .control || mods == [.control, .shift]))
        let item = tabKey ? nil : menuItem(for: event, in: NSApp.mainMenu)
        guard tabKey || (item.map { PageFullscreen.leavesFullscreenFirst(action: $0.action.map(NSStringFromSelector)) } ?? false) else {
            return false
        }
        if event.isARepeat { return true } // held down: one exit, not a burst of closes after it
        tab.exitFullscreen { [weak wc] in
            guard let wc, let window = wc.window else { return }
            window.makeKeyAndOrderFront(nil)
            if tabKey { _ = AppDelegate.handleTabKey(event, in: wc); return }
            guard let item, let action = item.action else { return }
            if let target = item.target { NSApp.sendAction(action, to: target, from: item); return }
            // The browser window's responder chain (its controller included), then the app's.
            if window.firstResponder?.tryToPerform(action, with: item) != true { NSApp.sendAction(action, to: nil, from: item) }
        }
        return true
    }
}
