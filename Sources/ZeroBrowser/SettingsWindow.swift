import AppKit
import BrowserCore

/// Where settings are read and written. The app uses `.standard`; every test
/// mode swaps in a throwaway suite first, so a test (or a click in Settings
/// during one) never changes the user's real settings.
enum AppSettings {
    static var defaults: UserDefaults = .standard
    /// This run's own suite (two test runs at once never share one).
    private(set) static var testSuite: String?

    /// A suite for this test run, removed again at quit. A suite still falls
    /// back to the app's own domain for keys it lacks, so every setting is
    /// written into it: the user's real values never show through.
    static func useTestSuite() {
        let name = "org.zerosoft.browser.test-settings.\(ProcessInfo.processInfo.processIdentifier).\(UUID().uuidString.prefix(8))"
        guard let suite = UserDefaults(suiteName: name) else { fatalError("no test settings suite") }
        testSuite = name
        defaults = suite
        for k in [BrowserSettings.Key.restoreSession, .saveHistory, .httpsOnly] { BrowserSettings.set(k, true, in: suite) }
        BrowserSettings.setSleepMinutes(BrowserSettings.defaultSleepMinutes, in: suite)
        BrowserSettings.setHistoryDays(History.retentionDays, in: suite)
        BrowserSettings.setPrintBackgrounds(false, in: suite)
        BrowserSettings.setSwitchToNewTabs(false, in: suite)
        BrowserSettings.setAutoplayDefault(.default, in: suite)
        BrowserSettings.setReaderAppearance(.default, in: suite)
        BrowserSettings.setShowsStatusBar(true, in: suite)
    }

    static func cleanUpTestSuite() {
        guard let testSuite else { return }
        defaults.removePersistentDomain(forName: testSuite)
    }
}

/// Settings (⌘,): a native window with toolbar panes, like Safari's. Every
/// switch applies right away, no restart. One window, built on first use.
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    static let shared = SettingsWindowController()

    let general = GeneralSettingsPane()
    let privacy = PrivacySettingsPane()
    private let tabs = NSTabViewController()

    private init() {
        let window = SettingsWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 300),
                                    styleMask: [.titled, .closable], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.toolbarStyle = .preference
        super.init(window: window)
        tabs.tabStyle = .toolbar
        for (pane, title, symbol) in [(general as NSViewController, "General", "gearshape"), (privacy, "Privacy", "hand.raised")] {
            let item = NSTabViewItem(viewController: pane)
            item.label = title
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
            tabs.addTabViewItem(item)
        }
        window.contentViewController = tabs
        window.delegate = self
        window.center()
    }

    required init?(coder: NSCoder) { fatalError() }

    func show() {
        general.refresh()
        privacy.refresh()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    func select(_ index: Int) { tabs.selectedTabViewItemIndex = index }
}

/// ⌘W closes Settings (the File menu's Close Tab is for browser windows).
final class SettingsWindow: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if mods == .command, event.charactersIgnoringModifiers?.lowercased() == "w" || event.keyCode == 13 {
            performClose(nil); return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

// MARK: Pane building

enum SettingsLayout {
    static func checkbox(_ title: String, id: String, target: AnyObject, action: Selector) -> NSButton {
        let b = NSButton(checkboxWithTitle: title, target: target, action: action)
        b.identifier = NSUserInterfaceItemIdentifier(id)
        return b
    }

    /// The small grey explanation under a control.
    static func note(_ text: String) -> NSTextField {
        let f = NSTextField(wrappingLabelWithString: text)
        f.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        f.textColor = .secondaryLabelColor
        f.preferredMaxLayoutWidth = 320
        return f
    }

    static func label(_ text: String) -> NSTextField {
        let f = NSTextField(labelWithString: text)
        f.alignment = .right
        return f
    }

    /// A control with its note below it, indented to line up with the
    /// checkbox title.
    static func stack(_ control: NSView, note text: String?) -> NSView {
        let s = NSStackView(views: [control])
        s.orientation = .vertical
        s.alignment = .leading
        s.spacing = 2
        if let text {
            let n = note(text)
            let wrap = NSStackView(views: [n])
            wrap.edgeInsets = NSEdgeInsets(top: 0, left: control is NSButton ? 20 : 0, bottom: 0, right: 0)
            s.addArrangedSubview(wrap)
        }
        return s
    }

    /// Safari-style rows: right-aligned label, control (and note) on the right.
    static func grid(_ rows: [(String, NSView)]) -> NSGridView {
        let grid = NSGridView(views: rows.map { [label($0.0), $0.1] })
        grid.rowSpacing = 14
        grid.columnSpacing = 8
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 0).width = 150
        for i in 0..<grid.numberOfRows { grid.row(at: i).yPlacement = .top }
        return grid
    }

    /// The window takes the pane's own height (the tab controller resizes
    /// to `preferredContentSize` on switch); the open pane resizes now.
    static func fit(_ pane: NSViewController) {
        pane.view.layoutSubtreeIfNeeded()
        let size = pane.view.fittingSize
        pane.preferredContentSize = size
        guard let window = pane.view.window, window.contentViewController?.children.contains(where: { $0 === pane && pane.view.superview != nil }) == true else { return }
        var frame = window.frame
        let content = window.frameRect(forContentRect: NSRect(origin: .zero, size: size))
        frame.origin.y += frame.height - content.height
        frame.size = content.size
        window.setFrame(frame, display: true, animate: window.isVisible)
    }

    static func container(_ views: [NSView]) -> NSView {
        let s = NSStackView(views: views)
        s.orientation = .vertical
        s.alignment = .leading
        s.spacing = 16
        s.edgeInsets = NSEdgeInsets(top: 24, left: 24, bottom: 24, right: 32)
        s.translatesAutoresizingMaskIntoConstraints = false
        let v = NSView()
        v.addSubview(s)
        NSLayoutConstraint.activate([
            s.topAnchor.constraint(equalTo: v.topAnchor), s.bottomAnchor.constraint(equalTo: v.bottomAnchor),
            s.leadingAnchor.constraint(equalTo: v.leadingAnchor), s.trailingAnchor.constraint(equalTo: v.trailingAnchor),
            v.widthAnchor.constraint(equalToConstant: 560),
        ])
        return v
    }
}

// MARK: General

final class GeneralSettingsPane: NSViewController {
    private(set) var restore: NSButton!
    private(set) var bookmarksBar: NSButton!
    private(set) var printBackgrounds: NSButton!
    private(set) var switchToNewTabs: NSButton!
    private(set) var webInspector: NSButton!
    private(set) var advancedToggle: NSButton!
    private(set) var advanced: NSView!
    private(set) var sleep: NSPopUpButton!
    private(set) var autoplay: NSPopUpButton!

    override func loadView() {
        restore = SettingsLayout.checkbox("Reopen windows and tabs from last time", id: "restoreSession", target: self, action: #selector(toggleRestore(_:)))
        bookmarksBar = SettingsLayout.checkbox("Show bookmarks bar", id: "showBookmarksBar", target: self, action: #selector(toggleBar(_:)))
        printBackgrounds = SettingsLayout.checkbox("Print backgrounds", id: "printBackgrounds", target: self, action: #selector(togglePrintBackgrounds(_:)))
        switchToNewTabs = SettingsLayout.checkbox("Switch to new tabs right away", id: "switchToNewTabs", target: self, action: #selector(toggleSwitchToNewTabs(_:)))
        webInspector = SettingsLayout.checkbox("Allow Web Inspector", id: "allowWebInspector", target: self, action: #selector(toggleWebInspector(_:)))
        sleep = NSPopUpButton(frame: .zero, pullsDown: false)
        sleep.identifier = NSUserInterfaceItemIdentifier("tabSleep")
        sleep.target = self
        sleep.action = #selector(chooseSleep(_:))
        sleep.setAccessibilityLabel("Tab sleep")
        autoplay = NSPopUpButton(frame: .zero, pullsDown: false)
        autoplay.identifier = NSUserInterfaceItemIdentifier("autoplayDefault")
        for p in AutoplayPolicy.allCases {
            autoplay.addItem(withTitle: p.title)
            autoplay.lastItem?.tag = p.rawValue
        }
        autoplay.target = self
        autoplay.action = #selector(chooseAutoplay(_:))
        autoplay.setAccessibilityLabel("Auto-Play")
        // Without WebKit's per-page call only the built-in floor (media
        // with sound waits for a click) applies: nothing to choose.
        autoplay.isEnabled = BrowserWindowController.canSetAutoplay
        let main = SettingsLayout.grid([
            ("Startup:", SettingsLayout.stack(restore, note: "Kept on this Mac only. Private windows never come back. Turning this off forgets the last session.")),
            ("Bookmarks:", SettingsLayout.stack(bookmarksBar, note: "Also View ▸ Show Bookmarks Bar (⇧⌘B).")),
            ("Printing:", SettingsLayout.stack(printBackgrounds, note: "Includes the page's background colors and images when you print or export as PDF. Off saves ink.")),
            ("Auto-Play:", SettingsLayout.stack(autoplay, note: "For sites without their own choice in Site Info (the button before the address). Applies from each page's next load.")),
        ])
        advanced = SettingsLayout.grid([
            ("New tabs:", SettingsLayout.stack(switchToNewTabs, note: "For links you ⌘-click or middle-click, and Open in New Tab from a link's or image's menu. Hold ⇧ as you click to get the other way.")),
            ("Tab sleep:", SettingsLayout.stack(sleep, note: "When a background tab sleeps, it frees its memory and reloads when you go back to it. When the Mac runs low on memory, tabs sleep sooner.")),
            ("Developers:", SettingsLayout.stack(webInspector, note: "With Safari's \u{201C}Show features for web developers\u{201D} on, inspect a page from Safari ▸ Develop ▸ your Mac's name. While on, any Web Inspector on this Mac can read and change the pages you open here. Never in private windows.")),
        ])
        advanced.isHidden = true
        advancedToggle = NSButton(title: "", target: self, action: #selector(toggleAdvanced(_:)))
        advancedToggle.bezelStyle = .disclosure
        advancedToggle.setButtonType(.pushOnPushOff)
        advancedToggle.identifier = NSUserInterfaceItemIdentifier("advancedToggle")
        let advancedLabel = NSTextField(labelWithString: "Advanced")
        let header = NSStackView(views: [advancedToggle, advancedLabel])
        header.spacing = 4
        let click = NSClickGestureRecognizer(target: self, action: #selector(clickAdvancedLabel(_:)))
        advancedLabel.addGestureRecognizer(click)
        view = SettingsLayout.container([main, header, advanced])
        NotificationCenter.default.addObserver(self, selector: #selector(barChanged), name: BookmarksBarSetting.didChange, object: nil)
        refresh()
        SettingsLayout.fit(self)
    }

    func refresh() {
        guard isViewLoaded else { return }
        restore.state = SessionManager.userWantsRestore ? .on : .off
        bookmarksBar.state = BookmarksBarSetting.isShown ? .on : .off
        printBackgrounds.state = BrowserSettings.printBackgrounds(in: AppSettings.defaults) ? .on : .off
        switchToNewTabs.state = BrowserSettings.switchToNewTabs(in: AppSettings.defaults) ? .on : .off
        webInspector.state = BrowserSettings.allowsWebInspector(in: AppSettings.defaults) ? .on : .off
        autoplay.selectItem(withTag: BrowserSettings.autoplayDefault(in: AppSettings.defaults).rawValue)
        let current = BrowserSettings.sleepMinutes(in: AppSettings.defaults)
        sleep.removeAllItems()
        for m in BrowserSettings.sleepMenu(current: current) {
            sleep.addItem(withTitle: BrowserSettings.sleepTitle(m))
            sleep.lastItem?.representedObject = m
        }
        sleep.selectItem(at: sleep.itemArray.firstIndex { ($0.representedObject as? Double) == current } ?? 0)
    }

    @objc func toggleRestore(_ sender: NSButton) {
        BrowserSettings.set(.restoreSession, sender.state == .on, in: AppSettings.defaults)
        SessionManager.shared.userChangedRestore()
    }

    @objc func toggleBar(_ sender: NSButton) { BookmarksBarSetting.isShown = sender.state == .on }

    /// Read when Print… or Export as PDF… starts (never while a sheet is up).
    @objc func togglePrintBackgrounds(_ sender: NSButton) {
        BrowserSettings.setPrintBackgrounds(sender.state == .on, in: AppSettings.defaults)
    }

    /// Read at each click or menu choice: applies to the next new tab.
    @objc func toggleSwitchToNewTabs(_ sender: NSButton) {
        BrowserSettings.setSwitchToNewTabs(sender.state == .on, in: AppSettings.defaults)
    }

    /// Applies at once to every open tab's page (asleep tabs on waking).
    @objc func toggleWebInspector(_ sender: NSButton) {
        BrowserSettings.setAllowsWebInspector(sender.state == .on, in: AppSettings.defaults)
        for wc in (NSApp.delegate as? AppDelegate)?.windows ?? [] {
            for tab in wc.tabs { tab.applyInspectable() }
        }
    }

    @objc private func barChanged() { bookmarksBar?.state = BookmarksBarSetting.isShown ? .on : .off }

    /// Read at each main-frame navigation decision: applies from the next load.
    @objc func chooseAutoplay(_ sender: NSPopUpButton) {
        guard let p = AutoplayPolicy(rawValue: sender.selectedTag()) else { return }
        BrowserSettings.setAutoplayDefault(p, in: AppSettings.defaults)
        // An open Site Info shows what its site gets now.
        NotificationCenter.default.post(name: SiteInfo.exceptionsChanged, object: nil)
    }

    @objc func chooseSleep(_ sender: NSPopUpButton) {
        guard let m = sender.selectedItem?.representedObject as? Double else { return }
        BrowserSettings.setSleepMinutes(m, in: AppSettings.defaults)
    }

    @objc func toggleAdvanced(_ sender: NSButton) {
        advanced.isHidden = sender.state != .on
        SettingsLayout.fit(self)
    }

    @objc private func clickAdvancedLabel(_ g: NSGestureRecognizer) {
        advancedToggle.state = advancedToggle.state == .on ? .off : .on
        toggleAdvanced(advancedToggle)
    }
}

// MARK: Privacy

final class PrivacySettingsPane: NSViewController {
    private(set) var history: NSButton!
    private(set) var httpsOnly: NSButton!
    private(set) var keepFor: NSPopUpButton!
    private(set) var manageData: NSButton!
    /// Manage Website Data… while it is open.
    private(set) var websiteData: WebsiteDataSheet?
    /// The "turn off history?" sheet while it is up (tests).
    private(set) var historyAlert: NSAlert?
    /// The "remove older history now?" sheet while it is up (tests).
    private(set) var expireAlert: NSAlert?

    override func loadView() {
        history = SettingsLayout.checkbox("Keep browsing history", id: "saveHistory", target: self, action: #selector(toggleHistory(_:)))
        httpsOnly = SettingsLayout.checkbox("HTTPS-Only Mode", id: "httpsOnly", target: self, action: #selector(toggleHTTPS(_:)))
        keepFor = NSPopUpButton(frame: .zero, pullsDown: false)
        keepFor.identifier = NSUserInterfaceItemIdentifier("historyDays")
        keepFor.target = self
        keepFor.action = #selector(chooseKeepFor(_:))
        keepFor.setAccessibilityLabel("Remove history items")
        manageData = NSButton(title: "Manage Website Data…", target: self, action: #selector(openWebsiteData(_:)))
        manageData.identifier = NSUserInterfaceItemIdentifier("manageWebsiteData")
        let grid = SettingsLayout.grid([
            ("History:", SettingsLayout.stack(history, note: "Kept on this Mac only, for address bar suggestions and the History menu. Turning this off deletes it, with the zoom you set for each site. Private windows never keep history.")),
            ("Remove history items:", SettingsLayout.stack(keepFor, note: "Pages you haven't visited in that time, and the zoom of sites you haven't visited, are removed from this Mac. Checked every hour.")),
            ("Website data:", SettingsLayout.stack(manageData, note: "See which websites keep cookies and data on this Mac, and remove them one by one or all at once.")),
            ("Connections:", SettingsLayout.stack(httpsOnly, note: "Opens every site over HTTPS, and asks before loading one that only works over plain HTTP, where others on the network can read and change the page.")),
        ])
        view = SettingsLayout.container([grid])
        refresh()
        SettingsLayout.fit(self)
    }

    func refresh() {
        guard isViewLoaded else { return }
        history.state = HistoryManager.userWantsHistory ? .on : .off
        httpsOnly.state = HTTPSOnly.enabledByUser ? .on : .off
        let current = HistoryManager.keepDays
        keepFor.removeAllItems()
        for days in BrowserSettings.historyDaysMenu(current: current) {
            keepFor.addItem(withTitle: BrowserSettings.historyDaysTitle(days))
            keepFor.lastItem?.representedObject = days
        }
        keepFor.selectItem(at: keepFor.itemArray.firstIndex { ($0.representedObject as? Int) == current } ?? 0)
        keepFor.isEnabled = history.state == .on
    }

    /// A shorter period that would remove pages or zooms now asks first
    /// (Return and Escape cancel); otherwise it applies right away. While
    /// history is still loading, the question waits for it: what would go
    /// isn't known yet.
    @objc func chooseKeepFor(_ sender: NSPopUpButton) {
        guard let days = sender.selectedItem?.representedObject as? Int, days != HistoryManager.keepDays else { return }
        refresh() // shows the old period until applied or confirmed
        HistoryManager.shared.whenLoaded { [weak self] in self?.confirmKeepFor(days) }
    }

    private func confirmKeepFor(_ days: Int) {
        guard days != HistoryManager.keepDays else { return }
        let pages = HistoryManager.shared.pagesOlder(thanDays: days)
        let zooms = ZoomManager.shared.sitesOlder(thanDays: days)
        guard pages + zooms > 0, let window = view.window, window.attachedSheet == nil else { return applyKeepFor(days) }
        let alert = NSAlert()
        alert.alertStyle = .warning
        let period = BrowserSettings.historyDaysTitle(days).replacingOccurrences(of: "After ", with: "")
        alert.messageText = "Remove history older than \(period)?"
        alert.informativeText = Self.expireText(pages: pages, zooms: zooms, period: period)
        let remove = alert.addButton(withTitle: "Remove")
        remove.hasDestructiveAction = true
        let cancel = alert.addButton(withTitle: "Cancel")
        expireAlert = alert
        let escape = SheetKeys.escapeCancels(alert, on: window)
        alert.beginSheetModal(for: window) { [weak self] response in
            SheetKeys.remove(escape)
            self?.expireAlert = nil
            guard response == .alertFirstButtonReturn else { return }
            self?.applyKeepFor(days)
        }
        remove.keyEquivalent = ""
        cancel.keyEquivalent = "\r"
    }

    static func expireText(pages: Int, zooms: Int, period: String) -> String {
        let what: String
        if pages > 0 {
            what = "\(pages == 1 ? "1 page" : "\(pages) pages") you haven't visited in \(period) \(pages == 1 ? "is" : "are") removed from this Mac now, with the zoom of sites you haven't visited since."
        } else {
            what = "The zoom you set for \(zooms == 1 ? "1 site" : "\(zooms) sites") you haven't visited in \(period) is removed from this Mac now."
        }
        return what + " Bookmarks, cookies and open tabs stay."
    }

    /// The normal windows' store (`HistoryMenu.websiteDataStore`, which
    /// tests point at an in-memory one).
    @objc func openWebsiteData(_ sender: Any?) {
        guard let window = view.window, window.attachedSheet == nil else { return }
        let sheet = WebsiteDataSheet(store: HistoryMenu.websiteDataStore())
        websiteData = sheet
        guard let panel = sheet.window else { return }
        window.beginSheet(panel) { [weak self] _ in self?.websiteData = nil }
    }

    private func applyKeepFor(_ days: Int) {
        BrowserSettings.setHistoryDays(days, in: AppSettings.defaults)
        HistoryManager.shared.expireOld(now: Date())
        refresh()
    }

    @objc func toggleHistory(_ sender: NSButton) {
        if sender.state == .on {
            setHistory(true)
            return
        }
        // Turning it off deletes history: ask first. Cancel is the default.
        sender.state = .on
        guard let window = view.window else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Stop keeping browsing history?"
        alert.informativeText = "Your history on this Mac is deleted now, with the zoom you set for each site. Bookmarks, cookies and open tabs stay."
        let off = alert.addButton(withTitle: "Turn Off and Delete")
        off.hasDestructiveAction = true
        let cancel = alert.addButton(withTitle: "Cancel")
        historyAlert = alert
        let escape = SheetKeys.escapeCancels(alert, on: window)
        alert.beginSheetModal(for: window) { [weak self] response in
            SheetKeys.remove(escape)
            self?.historyAlert = nil
            guard response == .alertFirstButtonReturn else { return }
            self?.setHistory(false)
        }
        // NSAlert assigns key equivalents while laying out: Return is Cancel.
        off.keyEquivalent = ""
        cancel.keyEquivalent = "\r"
    }

    private func setHistory(_ on: Bool) {
        BrowserSettings.set(.saveHistory, on, in: AppSettings.defaults)
        HistoryManager.shared.userChangedSaving()
        ZoomManager.shared.userChangedSaving()
        HiddenItemsManager.shared.userChangedSaving()
        history.state = on ? .on : .off
        keepFor.isEnabled = on
    }

    /// Applies to every open window now (private ones keep their own
    /// exceptions, but follow the mode).
    @objc func toggleHTTPS(_ sender: NSButton) {
        let on = sender.state == .on
        BrowserSettings.set(.httpsOnly, on, in: AppSettings.defaults)
        SiteExceptionStore.shared.https.enabled = on
        for w in (NSApp.delegate as? AppDelegate)?.windows ?? [] where w.exceptions !== SiteExceptionStore.shared {
            w.exceptions.https.enabled = on
        }
    }
}
