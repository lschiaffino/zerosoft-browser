import AppKit
import BrowserCore

/// Whether windows show the bookmarks bar (⇧⌘B). One setting for every
/// window, remembered in the app's defaults; test sessions keep it in
/// memory only.
enum BookmarksBarSetting {
    static let didChange = Notification.Name("ZeroBookmarksBarDidChange")
    static let key = "ShowBookmarksBar"
    /// False in test sessions: never touch the real defaults.
    static var persists = true
    private static var memory: Bool?

    static var isShown: Bool {
        get { memory ?? (persists ? UserDefaults.standard.bool(forKey: key) : false) }
        set {
            memory = newValue
            if persists { UserDefaults.standard.set(newValue, forKey: key) }
            NotificationCenter.default.post(name: didChange, object: nil)
        }
    }
}

/// The bar under the toolbar: bookmarks in list order as buttons, as many
/// as fit (BookmarksBarLayout); a » button lists the rest with their real
/// sites. Click opens in this tab, ⌘-click in a new background tab; the
/// context menu has Open in New Tab, Copy Address and Delete.
final class BookmarksBarView: NSView {
    static let height: CGFloat = 26
    /// Opens a bookmark: in the current tab, or a background tab.
    var onOpen: ((Bookmark, _ background: Bool) -> Void)?

    private var buttons: [BookmarkBarButton] = []
    private var items: [Bookmark] = []
    private(set) var visibleCount = 0
    let chevron = NSButton(image: NSImage(systemSymbolName: "chevron.right.2", accessibilityDescription: "More Bookmarks") ?? NSImage(),
                           target: nil, action: nil)
    private let emptyLabel = NSTextField(labelWithString: "Pages you bookmark with \u{2318}D appear here.")
    private let separator = NSBox()
    private var generation = -1
    private static let spacing: CGFloat = 2
    private static let inset: CGFloat = 10
    private static let chevronWidth: CGFloat = 24

    override init(frame: NSRect) {
        super.init(frame: frame)
        chevron.bezelStyle = .accessoryBarAction
        chevron.showsBorderOnlyWhileMouseInside = true
        chevron.target = self
        chevron.action = #selector(showOverflow(_:))
        chevron.toolTip = "More bookmarks"
        emptyLabel.font = .systemFont(ofSize: 11)
        emptyLabel.textColor = .tertiaryLabelColor
        separator.boxType = .separator
        for v in [chevron, emptyLabel, separator] as [NSView] { addSubview(v) }
        clipsToBounds = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Test aid: the buttons on screen, and the » menu's items.
    var visibleButtonsForTest: [NSButton] { Array(buttons.prefix(visibleCount)) }
    var overflowItemsForTest: [NSMenuItem] { overflowMenu().items }
    var isEmptyNoteShown: Bool { !emptyLabel.isHidden }

    /// Rebuilds the buttons after the bookmarks changed (cheap no-op otherwise).
    func reload() {
        let mgr = BookmarkManager.shared
        guard mgr.generation != generation else { return }
        generation = mgr.generation
        items = mgr.bookmarks.items
        buttons.forEach { $0.removeFromSuperview() }
        buttons = items.prefix(BookmarksBarLayout.maxButtons).map { b in
            let button = BookmarkBarButton(title: BookmarksBarLayout.title(b), target: self, action: #selector(open(_:)))
            button.bookmarkID = b.id
            // The accessory-bar style (Safari's Favorites bar look): full-
            // strength text, a rounded highlight under the pointer.
            button.bezelStyle = .accessoryBarAction
            button.showsBorderOnlyWhileMouseInside = true
            button.font = .systemFont(ofSize: 12)
            button.lineBreakMode = .byTruncatingTail
            button.contentTintColor = .labelColor
            let help = BookmarksBarLayout.help(b)
            button.toolTip = help
            button.setAccessibilityLabel(help.replacingOccurrences(of: "\n", with: ", "))
            button.bar = self
            button.sizeToFit()
            addSubview(button)
            return button
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        separator.frame = NSRect(x: 0, y: 0, width: bounds.width, height: 1)
        emptyLabel.isHidden = !items.isEmpty
        if items.isEmpty {
            emptyLabel.sizeToFit()
            emptyLabel.frame.origin = NSPoint(x: Self.inset + 4, y: (h - emptyLabel.frame.height) / 2)
        }
        let available = Double(bounds.width - 2 * Self.inset)
        let widths = buttons.map { Double($0.fittingSize.width) }
        visibleCount = BookmarksBarLayout.fitCount(widths: widths, total: items.count, available: available, spacing: Double(Self.spacing),
                                                   chevron: Double(Self.chevronWidth))
        var x = Self.inset
        for (i, b) in buttons.enumerated() {
            b.isHidden = i >= visibleCount
            guard !b.isHidden else { continue }
            let w = b.fittingSize.width
            b.frame = NSRect(x: x, y: (h - 20) / 2, width: w, height: 20)
            x += w + Self.spacing
        }
        chevron.isHidden = visibleCount >= items.count
        chevron.frame = NSRect(x: bounds.width - Self.inset - Self.chevronWidth, y: (h - 20) / 2, width: Self.chevronWidth, height: 20)
    }

    private func bookmark(_ sender: Any?) -> Bookmark? {
        let id = (sender as? BookmarkBarButton)?.bookmarkID ?? (sender as? NSMenuItem)?.representedObject as? UUID
        return id.flatMap { BookmarkManager.shared.bookmarks.bookmark(id: $0) }
    }

    @objc func open(_ sender: Any?) {
        guard let b = bookmark(sender) else { return }
        onOpen?(b, NSApp.currentEvent?.modifierFlags.contains(.command) == true)
    }

    @objc func openInNewTab(_ sender: Any?) {
        guard let b = bookmark(sender) else { return }
        onOpen?(b, true)
    }

    @objc func copyAddress(_ sender: Any?) {
        guard let b = bookmark(sender) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(b.url, forType: .string)
    }

    @objc func delete(_ sender: Any?) {
        guard let b = bookmark(sender) else { return }
        BookmarkManager.shared.remove(b.id)
    }

    /// The bookmarks that didn't fit, each with its real site.
    func overflowMenu() -> NSMenu {
        let menu = NSMenu()
        let rest = items.dropFirst(visibleCount)
        // Capped like the Bookmarks menu: 10,000 items would stall the click.
        for b in rest.prefix(BookmarksMenu.maxItems) {
            let item = BookmarksMenu.item(for: b, target: self)
            item.action = #selector(open(_:))
            menu.addItem(item)
        }
        if rest.count > BookmarksMenu.maxItems {
            let more = NSMenuItem(title: "\(rest.count - BookmarksMenu.maxItems) more not shown", action: nil, keyEquivalent: "")
            more.isEnabled = false
            menu.addItem(more)
        }
        return menu
    }

    @objc func showOverflow(_ sender: Any?) {
        overflowMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: chevron.bounds.maxY + 4), in: chevron)
    }

    func contextMenu(for id: UUID) -> NSMenu {
        let menu = NSMenu()
        for (title, action) in [("Open in New Tab", #selector(openInNewTab(_:))), ("Copy Address", #selector(copyAddress(_:))),
                                ("Delete", #selector(delete(_:)))] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = id
            menu.addItem(item)
        }
        return menu
    }
}

extension BrowserWindowController: NSMenuItemValidation {
    /// Renames View ▸ Show/Hide Bookmarks Bar, greys out Print… and
    /// Export as PDF… when there's no page to print (see PagePrinting), Save
    /// As… also on a page that isn't a web page (see PageSaving), Share… the
    /// same (see PageSharing), and
    /// Close Other Tabs with one tab, and Stop with nothing loading; every
    /// other item stays enabled.
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(toggleBookmarksBar(_:)) {
            item.title = BookmarksBarSetting.isShown ? "Hide Bookmarks Bar" : "Show Bookmarks Bar"
        }
        if item.action == #selector(toggleStatusBar(_:)) { item.title = BrowserSettings.statusBarMenuTitle(shown: Self.showsStatusBar) }
        if item.action == #selector(toggleVerticalTabs(_:)) { item.title = Self.verticalTabsMenuTitle() }
        if item.action == #selector(toggleTabColumnCollapsed(_:)) {
            item.title = Self.collapseTabColumnMenuTitle()
            // The right-click menu beside top tabs (no shortcut there) leaves it out.
            item.isHidden = !VerticalTabsSetting.isOn && item.keyEquivalent.isEmpty
            return VerticalTabsSetting.isOn
        }
        if item.action == #selector(chooseReaderAppearance(_:)) { return validateReaderAppearance(item) }
        if item.action == #selector(toggleReader(_:)) {
            item.title = isReaderShown ? "Hide Reader" : "Show Reader"
            return isReaderShown || (current.map(canShowReader) ?? false)
        }
        if item.action == #selector(togglePictureInPicture(_:)) { return canTogglePictureInPicture }
        if item.action == #selector(toggleHidingItems(_:)) || item.action == #selector(showHiddenItems(_:)) { return validateHiddenItems(item) }
        if item.action == #selector(closeOtherTabs(_:)) { return tabs.count > 1 }
        // ⇧⌘T says what it brings back: this window's tab or a closed window.
        if item.action == #selector(reopenClosedTab(_:)) {
            let target = reopenTarget
            item.title = target == .window ? "Reopen Closed Window" : "Reopen Closed Tab"
            return target != nil
        }
        if item.action == #selector(stopLoading(_:)) { return canStopLoading }
        if item.action == #selector(moveTabLeft(_:)) { return canMoveCurrentTab(by: -1) }
        if item.action == #selector(moveTabRight(_:)) { return canMoveCurrentTab(by: 1) }
        if item.action == #selector(mergeAllWindows(_:)) { return canMergeAllWindows }
        if item.action == #selector(reloadWithoutBlocking(_:)) { return current.map(canReloadWithoutBlocking) ?? false }
        if item.action == #selector(savePageAs(_:)) { return savableWebView != nil }
        if item.action == #selector(sharePage(_:)) { return shareableURL != nil }
        if item.action == #selector(openFile(_:)) { return window?.attachedSheet == nil }
        if item.action == #selector(printPage(_:)) || item.action == #selector(exportPDF(_:)) {
            return printableWebView != nil
        }
        return true
    }
}

final class BookmarkBarButton: NSButton {
    var bookmarkID: UUID?
    weak var bar: BookmarksBarView?

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let bookmarkID, let bar else { return nil }
        return bar.contextMenu(for: bookmarkID)
    }
}
