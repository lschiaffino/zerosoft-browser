import AppKit
import BrowserCore

/// Local bookmarks (⌘D, the star in the address bar, the Bookmarks menu).
///
/// Lives in ~/Library/Application Support/ZeroBrowser/bookmarks.json (0600)
/// and never on the network: no sync, no favicon fetches. Test modes keep
/// bookmarks in memory only unless given `--bookmarks-file path`.
/// An unreadable file is set aside, never overwritten: bookmarks are things
/// the user chose to keep.
final class BookmarkManager {
    static let shared = BookmarkManager()
    static let didChange = Notification.Name("ZeroBookmarksDidChange")

    private(set) var bookmarks = Bookmarks()
    private(set) var loaded = false
    private var file: URL? = BookmarkManager.defaultURL
    private let io = DispatchQueue(label: "zerosoft.bookmarks.io", qos: .utility)

    static var defaultURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("ZeroBrowser", isDirectory: true).appendingPathComponent("bookmarks.json")
    }

    func configure(testMode: Bool, customFile: URL?) {
        if let customFile { file = customFile } else if testMode { file = nil }
        guard let url = file else { loaded = true; return }
        io.async {
            let state = Self.read(url)
            DispatchQueue.main.async { [weak self] in self?.finishLoading(state, from: url) }
        }
    }

    enum LoadState { case missing, parsed(Bookmarks), unusable, unreadable }

    /// "Unusable" (corrupt, oversized, newer version) is set aside; a read
    /// that failed for another reason (I/O, permissions) is left alone.
    static func read(_ url: URL) -> LoadState {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return .missing }
        guard let size = (try? fm.attributesOfItem(atPath: url.path))?[.size] as? Int else { return .unreadable }
        guard size <= Bookmarks.maxFileBytes else { return .unusable }
        guard let data = try? Data(contentsOf: url) else { return .unreadable }
        return Bookmarks.decode(data, now: Date()).map { .parsed($0) } ?? .unusable
    }

    private func finishLoading(_ state: LoadState, from url: URL) {
        // Bookmarks added before the file finished loading are kept after it.
        let early = bookmarks.items
        switch state {
        case .missing: break
        case .parsed(let parsed): bookmarks = parsed
        case .unusable:
            let aside = url.deletingLastPathComponent().appendingPathComponent("bookmarks.bad-\(UUID().uuidString.prefix(8)).json")
            do {
                try FileManager.default.moveItem(at: url, to: aside)
                NSLog("zerosoft: bookmarks file unusable, moved to \(aside.lastPathComponent)")
            } catch {
                // Couldn't set it aside: never write over it. Memory only until quit.
                file = nil
                NSLog("zerosoft: bookmarks file unusable and could not be moved; not saving this session")
            }
        case .unreadable:
            file = nil
            NSLog("zerosoft: bookmarks file could not be read; not saving this session")
        }
        for b in early where bookmarks.bookmark(for: URL(string: b.url)) == nil {
            bookmarks.restore(b, at: bookmarks.count)
        }
        loaded = true
        generation += 1
        if !early.isEmpty { save() }
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }

    func bookmark(for url: URL?) -> Bookmark? { bookmarks.bookmark(for: url) }

    @discardableResult
    func add(_ url: URL?, title: String?) -> Bookmark? {
        let before = bookmarks.count
        let b = bookmarks.add(url, title: title, at: Date())
        if bookmarks.count != before { changed() }
        return b
    }

    func rename(_ id: UUID, to title: String) {
        if bookmarks.rename(id: id, to: title) { changed() }
    }

    func remove(_ id: UUID) {
        if bookmarks.remove(id: id) != nil { changed() }
    }

    /// Bumped on every change, so the menu rebuilds only when needed.
    private(set) var generation = 0

    private func changed() {
        generation += 1
        save()
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }

    /// Bookmarks change only on a user action: written right away, in order,
    /// off the main thread. Nothing is written until the file has loaded, so
    /// a slow read can't be clobbered by an early save.
    private func save() {
        guard loaded, let url = file else { return }
        let snapshot = bookmarks
        io.async {
            do {
                try PrivateFile.write(try snapshot.encoded(), to: url)
            } catch {
                NSLog("zerosoft: bookmarks save failed: \(error.localizedDescription)")
            }
        }
    }

    /// App quit: blocks until pending writes are on disk.
    func flush() { io.sync {} }
}

/// Bookmarks menu: Bookmark This Page (⌘D) and the saved pages, each showing
/// its real site next to the name.
final class BookmarksMenu: NSObject, NSMenuDelegate {
    static let shared = BookmarksMenu()
    private var fixedItems = 0
    /// The list is rebuilt only after a change (BookmarkManager.generation).
    private var built: (menu: ObjectIdentifier, generation: Int)?
    /// A flat menu stops here (a manager window with search comes later).
    static let maxItems = 100
    private static let starImage = NSImage(systemSymbolName: "star", accessibilityDescription: nil)

    func build() -> NSMenu {
        let menu = NSMenu(title: "Bookmarks")
        built = nil
        // ⌘D itself is handled before the page sees it (AppDelegate); the
        // item shows the shortcut and works from the menu.
        let add = NSMenuItem(title: "Bookmark This Page…", action: #selector(BrowserWindowController.bookmarkPage(_:)), keyEquivalent: "d")
        menu.addItem(add)
        menu.addItem(.separator())
        fixedItems = menu.items.count
        menu.delegate = self
        return menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        let wc = BrowserWindowController.front
        menu.items.first?.title = wc?.currentBookmark != nil ? "Edit Bookmark…" : "Bookmark This Page…"
    }

    func menuWillOpen(_ menu: NSMenu) {
        let mgr = BookmarkManager.shared
        if let built, built.menu == ObjectIdentifier(menu), built.generation == mgr.generation { return }
        built = (ObjectIdentifier(menu), mgr.generation)
        while menu.items.count > fixedItems { menu.removeItem(at: fixedItems) }
        let items = mgr.bookmarks.items
        if items.isEmpty {
            let none = NSMenuItem(title: "No Bookmarks", action: nil, keyEquivalent: "")
            none.isEnabled = false
            menu.addItem(none)
        }
        for b in items.prefix(Self.maxItems) { menu.addItem(Self.item(for: b, target: self)) }
        if items.count > Self.maxItems {
            let more = NSMenuItem(title: "\(items.count - Self.maxItems) more not shown", action: nil, keyEquivalent: "")
            more.isEnabled = false
            menu.addItem(more)
        }
    }

    /// "Name   site" with the site in secondary color: a page can choose its
    /// title, not its host.
    static func item(for b: Bookmark, target: AnyObject) -> NSMenuItem {
        let name = Bookmarks.menuTitle(b)
        let item = NSMenuItem(title: name, action: #selector(openBookmark(_:)), keyEquivalent: "")
        item.target = target
        item.representedObject = b.id
        item.toolTip = b.url
        let font = NSFont.menuFont(ofSize: 0)
        let s = NSMutableAttributedString(string: name, attributes: [.font: font])
        if !b.host.isEmpty, name != b.host {
            s.append(NSAttributedString(string: "   " + b.host, attributes: [
                .font: NSFont.menuFont(ofSize: font.pointSize - 1), .foregroundColor: NSColor.secondaryLabelColor]))
        }
        item.attributedTitle = s
        item.image = starImage
        return item
    }

    /// Click: this tab. ⌘-click: a new background tab (Safari and Chrome).
    @objc func openBookmark(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID,
              let b = BookmarkManager.shared.bookmarks.bookmark(id: id), let url = URL(string: b.url),
              let wc = BrowserWindowController.front else { return }
        if NSApp.currentEvent?.modifierFlags.contains(.command) == true {
            wc.openInBackgroundTab(url)
        } else {
            wc.open(url, typed: true)
        }
    }
}

/// The popover under the star: name field, the site it belongs to, Remove
/// and Done. A changed name applies when it closes (Return, Done, click
/// outside, quitting the app), like Chrome's bubble; Escape in the field
/// keeps the old name.
final class BookmarkPopover: NSObject, NSPopoverDelegate, NSTextFieldDelegate {
    let popover = NSPopover()
    let nameField = NSTextField()
    private let id: UUID
    private let url: String
    private let originalTitle: String
    /// Removed, cancelled or already applied: nothing more to write.
    private var finished = false
    private var quitObserver: NSObjectProtocol?
    deinit { if let quitObserver { NotificationCenter.default.removeObserver(quitObserver) } }

    init(bookmark b: Bookmark, isNew: Bool) {
        id = b.id
        url = b.url
        originalTitle = b.title
        super.init()
        quitObserver = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { [weak self] _ in
            self?.apply()
            BookmarkManager.shared.flush()
        }
        let heading = NSTextField(labelWithString: isNew ? "Bookmark Added" : "Edit Bookmark")
        heading.font = .boldSystemFont(ofSize: 13)
        nameField.stringValue = b.title
        nameField.placeholderString = "Name"
        nameField.delegate = self
        nameField.setAccessibilityLabel("Bookmark name")
        nameField.widthAnchor.constraint(equalToConstant: 260).isActive = true
        let site = NSTextField(labelWithString: b.host)
        site.font = .systemFont(ofSize: 11)
        site.textColor = .secondaryLabelColor
        site.lineBreakMode = .byTruncatingMiddle
        site.toolTip = b.url
        site.setAccessibilityLabel("Site \(b.host)")
        let remove = NSButton(title: "Remove", target: self, action: #selector(removeBookmark(_:)))
        let done = NSButton(title: "Done", target: self, action: #selector(done(_:)))
        done.keyEquivalent = "\r"
        let buttons = NSStackView(views: [remove, NSView(), done])
        buttons.orientation = .horizontal
        let stack = NSStackView(views: [heading, nameField, site, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 16, bottom: 14, right: 16)
        buttons.widthAnchor.constraint(equalTo: nameField.widthAnchor).isActive = true
        let vc = NSViewController()
        vc.view = stack
        popover.contentViewController = vc
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
    }

    func show(relativeTo view: NSView) {
        popover.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
        nameField.window?.makeFirstResponder(nameField)
        nameField.currentEditor()?.selectAll(nil)
    }

    @objc func removeBookmark(_ sender: Any?) {
        finished = true
        BookmarkManager.shared.remove(resolvedID ?? id)
        popover.close()
    }

    @objc func done(_ sender: Any?) { popover.close() }


    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.insertNewline(_:)) { done(nil); return true }
        // Escape keeps the name it had.
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            finished = true
            popover.close()
            return true
        }
        return false
    }

    /// User-driven closes (Escape anywhere in the popover, click outside)
    /// come here; close() from Done/Return/Remove doesn't. Escape cancels.
    func popoverShouldClose(_ popover: NSPopover) -> Bool {
        if let e = NSApp.currentEvent, e.type == .keyDown, e.keyCode == 53 { finished = true }
        return true
    }

    func popoverWillClose(_ notification: Notification) { apply() }

    /// The bookmark this popover edits: by id, or by address if the id was
    /// merged away when the file finished loading.
    private var resolvedID: UUID? {
        let mgr = BookmarkManager.shared
        return mgr.bookmarks.bookmark(id: id)?.id ?? mgr.bookmark(for: URL(string: url))?.id
    }

    /// Only a name the user actually changed is written, so a stale popover
    /// in another window can't put back an older name.
    private func apply() {
        guard !finished else { return }
        finished = true
        let typed = nameField.stringValue
        guard typed != originalTitle, let target = resolvedID else { return }
        BookmarkManager.shared.rename(target, to: typed)
    }
}

