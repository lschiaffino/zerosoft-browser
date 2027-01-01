import AppKit
import BrowserCore
import WebKit

/// The notice over a full-screen page: which site it is and how to leave.
/// A child window of WebKit's full-screen window (so it follows it to its
/// Space), that clicks pass through, fading after `PageFullscreen.noticeSeconds`.
/// It comes back when the mouse reaches the top edge of the screen.
final class FullscreenNotice {
    private var panel: NSPanel?
    private var hideWork: DispatchWorkItem?
    /// Test aid: what the notice says while it is up, nil when it isn't.
    private(set) var shownText: (title: String, detail: String)?
    var panelForTest: NSPanel? { panel }
    /// Test aid: where the mouse is (screen coordinates).
    var mouseLocation: () -> NSPoint = { NSEvent.mouseLocation }
    /// Test aid: how many times it was shown since `begin`.
    private(set) var timesShown = 0
    private weak var window: NSWindow?
    private var title = ""
    private var edgeTimer: Timer?
    private var wasAtEdge = false
    private var shownAt = Date.distantPast
    /// Test aid: the top edge is being watched (only while a page is full screen).
    var isWatchingEdge: Bool { edgeTimer?.isValid == true }

    deinit { edgeTimer?.invalidate() }

    /// The screen the full-screen page fills (empty when off screen).
    private static func screenRect(of window: NSWindow) -> CGRect { window.screen?.frame ?? .zero }

    /// A page went full screen in `window`: show the notice and watch the
    /// top edge until `end`.
    func begin(over window: NSWindow, title: String) {
        end()
        self.window = window
        self.title = title
        timesShown = 0
        show(announce: true)
        wasAtEdge = PageFullscreen.isAtEdge(mouseLocation(), screen: Self.screenRect(of: window))
        // Four looks a second, only while a page is full screen.
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.lookAtEdge() }
        t.tolerance = 0.1
        RunLoop.main.add(t, forMode: .common)
        edgeTimer = t
    }

    /// Full screen ended.
    func end() {
        edgeTimer?.invalidate()
        edgeTimer = nil
        window = nil
        hide()
    }

    private func lookAtEdge() {
        // WebKit's window gone: nothing left to watch.
        guard let window else { edgeTimer?.invalidate(); edgeTimer = nil; return }
        guard window.isVisible else { return }
        let p = mouseLocation(), screen = Self.screenRect(of: window)
        if PageFullscreen.showsNoticeAgain(mouse: p, screen: screen, wasAtEdge: wasAtEdge, noticeUp: panel != nil,
                                           secondsSinceShown: Date().timeIntervalSince(shownAt)) {
            show(announce: false)
        }
        wasAtEdge = PageFullscreen.isAtEdge(p, screen: screen)
    }

    private func show(announce: Bool) {
        guard let window else { return }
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
        shownAt = Date()
        timesShown += 1
        // VoiceOver hears it too (once: the mouse bringing it back is visual).
        if announce {
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                                 userInfo: [.announcement: "\(title). \(PageFullscreen.noticeDetail).",
                                            .priority: NSAccessibilityPriorityLevel.high.rawValue])
        }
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

    /// Takes the notice down (it may come back from the edge until `end`).
    private func hide() {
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
    func pageFullscreenChanged(_ tab: Tab, tries: Int = 10) {
        guard tab === current, let wv = tab.liveWebView else {
            // Only the tab in front may be full screen.
            if tab.isFullscreen { tab.exitFullscreen {} }
            return
        }
        switch wv.fullscreenState {
        case .inFullscreen:
            // Never over a question on this window (a permission sheet, the
            // page's dialog, a file chooser): it would hide it.
            if PageFullscreen.refusesEntering(questionUp: window?.attachedSheet != nil || pageDialog != nil) {
                tab.exitFullscreen {}
                return
            }
            guard let fsWindow = wv.window, fsWindow !== window else {
                // Never full screen without the notice: wait for WebKit's
                // window a moment, else leave full screen.
                if tries > 0 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self, weak tab] in
                        guard let self, let tab, tab.liveWebView?.fullscreenState == .inFullscreen else { return }
                        self.pageFullscreenChanged(tab, tries: tries - 1)
                    }
                } else {
                    tab.exitFullscreen {}
                }
                return
            }
            // The site the address bar shows (not a provisional URL).
            fullscreenNotice.begin(over: fsWindow, title: PageFullscreen.noticeTitle(pageURL: tab.committedURL ?? wv.url))
        case .enteringFullscreen:
            break
        case .exitingFullscreen:
            fullscreenNotice.end()
        default:
            fullscreenNotice.end()
            // WebKit puts the page back where it was, except when the exit
            // ends late (the page was blocked in a dialog or hung): then the
            // web view is left in no window, or in WebKit's hidden one. The
            // tab in front gets it back.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self, weak tab] in
                guard let self, let tab, tab === self.current, !tab.isFullscreen,
                      let wv = tab.liveWebView, wv.superview !== self.webContainer else { return }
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
        // Validated as the browser window would, before leaving: a shortcut
        // that does nothing here (Move Group in a private window…) stays out.
        if let item, !isEnabled(item, in: wc) { return true }
        tab.exitFullscreen { [weak wc] in
            guard let wc, let window = wc.window else { return }
            window.makeKeyAndOrderFront(nil)
            if tabKey { _ = AppDelegate.handleTabKey(event, in: wc); return }
            guard let item, let action = item.action, isEnabled(item, in: wc) else { return }
            if let target = item.target { NSApp.sendAction(action, to: target, from: item); return }
            // The browser window's responder chain (its controller included), then the app's.
            if let r = responder(for: action, in: wc) { _ = r.tryToPerform(action, with: item) } else { NSApp.sendAction(action, to: nil, from: item) }
        }
        return true
    }

    /// The first responder of the browser window's chain that handles `action`.
    private static func responder(for action: Selector, in wc: BrowserWindowController) -> NSResponder? {
        var r: NSResponder? = wc.window?.firstResponder ?? wc.window
        while let x = r {
            if x.responds(to: action) { return x }
            r = x.nextResponder
        }
        return nil
    }

    /// As the menu would validate `item` with the browser window in front.
    private static func isEnabled(_ item: NSMenuItem, in wc: BrowserWindowController) -> Bool {
        guard let action = item.action else { return false }
        let target: AnyObject? = item.target ?? responder(for: action, in: wc) ?? NSApp.delegate
        guard let target, target.responds(to: action) else { return false }
        if let v = target as? NSMenuItemValidation { return v.validateMenuItem(item) }
        return true
    }
}
