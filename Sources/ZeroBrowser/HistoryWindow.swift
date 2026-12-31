import AppKit
import BrowserCore

/// Show All History (⌘Y), as in Safari: every page this Mac keeps, newest
/// first, under a header per day, with a search field. Return or a
/// double-click opens the page in a new tab of the front browser window
/// (with ⌘, behind its current tab, as a ⌘-clicked link); ⌫ deletes the
/// selected pages. Nothing here leaves the Mac.
final class HistoryWindowController: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate,
                                     NSSearchFieldDelegate, NSMenuItemValidation {
    static let shared = HistoryWindowController()

    enum Row: Equatable {
        case header(String)
        case page(HistoryEntry)
    }

    let field = NSSearchField()
    let table = HistoryTableView()
    private let footer = NSTextField(labelWithString: "")
    private let empty = NSTextField(labelWithString: "")
    private let scroll = NSScrollView()
    private(set) var rows: [Row] = []
    private var observer: NSObjectProtocol?
    private var dayObserver: NSObjectProtocol?
    private var reloadQueued = false
    private let time: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .none
        f.timeStyle = .short
        return f
    }()

    private init() {
        // SettingsWindow: ⌘W closes it (File ▸ Close Tab is for browser windows).
        let window = SettingsWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 540),
                                    styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: true)
        window.title = "History"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 480, height: 300)
        super.init(window: window)
        window.delegate = self
        build()
        // Centred the first time; after that, where it was left (a saved frame wins).
        window.center()
        window.setFrameAutosaveName("ZeroHistoryWindow")
    }

    required init?(coder: NSCoder) { fatalError() }

    private func build() {
        guard let content = window?.contentView else { return }
        field.placeholderString = "Search History"
        field.delegate = self
        field.sendsSearchStringImmediately = true
        field.target = self
        field.action = #selector(searchChanged(_:))
        field.setAccessibilityIdentifier("historySearch")
        let clear = NSButton(title: "Clear History…", target: HistoryMenu.shared, action: #selector(HistoryMenu.clearHistory(_:)))
        clear.bezelStyle = .rounded

        let column = NSTableColumn(identifier: .init("page"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .inset
        table.rowHeight = 22
        table.usesAutomaticRowHeights = false
        table.allowsMultipleSelection = true
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(openClicked(_:))
        table.owner = self
        table.setAccessibilityLabel("History")
        table.menu = contextMenu()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = false

        footer.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        footer.textColor = .secondaryLabelColor
        empty.font = .systemFont(ofSize: 15)
        empty.textColor = .secondaryLabelColor
        empty.alignment = .center

        for v in [field, clear, scroll, footer, empty] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(v)
        }
        NSLayoutConstraint.activate([
            field.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
            field.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            clear.leadingAnchor.constraint(equalTo: field.trailingAnchor, constant: 10),
            clear.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            clear.centerYAnchor.constraint(equalTo: field.centerYAnchor),
            scroll.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 10),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            footer.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 6),
            footer.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            footer.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -8),
            empty.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            empty.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
        ])
        clear.setContentHuggingPriority(.required, for: .horizontal)
    }

    private func contextMenu() -> NSMenu {
        let m = NSMenu()
        m.addItem(withTitle: "Open in New Tab", action: #selector(openSelected(_:)), keyEquivalent: "").target = self
        m.addItem(withTitle: "Open in New Window", action: #selector(openInNewWindow(_:)), keyEquivalent: "").target = self
        m.addItem(withTitle: "Copy Address", action: #selector(copyAddress(_:)), keyEquivalent: "").target = self
        m.addItem(.separator())
        m.addItem(withTitle: "Delete", action: #selector(deleteSelected(_:)), keyEquivalent: "").target = self
        return m
    }

    // MARK: Showing

    func show() {
        if observer == nil {
            observer = NotificationCenter.default.addObserver(forName: HistoryManager.didChange, object: nil, queue: .main) { [weak self] _ in
                self?.queueReload()
            }
            // Left open past midnight, "Today" moves on.
            dayObserver = NotificationCenter.default.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { [weak self] _ in
                self?.reload(keepingSelection: true)
            }
        }
        reload()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(field)
    }

    func windowWillClose(_ notification: Notification) {
        // Closed, it keeps no list of pages and stops following changes.
        for o in [observer, dayObserver].compactMap({ $0 }) { NotificationCenter.default.removeObserver(o) }
        observer = nil
        dayObserver = nil
        field.stringValue = ""
        lastAnnouncement = nil
        spoken = nil
        searchedText = ""
        announceWork?.cancel()
        rows = []
        table.reloadData()
    }

    /// Visits and title changes come in bursts (redirects, a title that
    /// ticks): at most one rebuild per `liveDelay`.
    static let liveDelay: TimeInterval = 0.25
    private func queueReload() {
        guard !reloadQueued else { return }
        reloadQueued = true
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.liveDelay) { [weak self] in
            self?.reloadQueued = false
            self?.reload(keepingSelection: true)
        }
    }

    func reload(keepingSelection: Bool = false) {
        let selected = keepingSelection ? Set(selectedEntries.map(\.url)) : []
        let mgr = HistoryManager.shared
        let now = Date()
        var out: [Row] = []
        var count = 0
        if mgr.enabled {
            for day in HistoryList.days(mgr.history, query: field.stringValue) {
                out.append(.header(HistoryList.title(of: day.start, now: now)))
                out += day.entries.map(Row.page)
                count += day.entries.count
            }
        }
        rows = out
        table.reloadData()
        if !selected.isEmpty {
            let keep = IndexSet(rows.indices.filter { if case .page(let e) = rows[$0] { return selected.contains(e.url) }; return false })
            table.selectRowIndexes(keep, byExtendingSelection: false)
        }
        let searching = !field.stringValue.trimmingCharacters(in: .whitespaces).isEmpty
        empty.stringValue = !mgr.enabled ? "History Is Off" : searching ? "No Results" : "No History"
        empty.isHidden = count > 0
        field.isEnabled = mgr.enabled
        footer.stringValue = mgr.enabled ? HistoryList.countText(count) : "Turn history on in Settings ▸ Privacy."
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        if case .header = rows[row] { return true }
        return false
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { !self.tableView(tableView, isGroupRow: row) }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        switch rows[row] {
        case .header(let title):
            let label = NSTextField(labelWithString: title)
            label.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold)
            label.textColor = .secondaryLabelColor
            return label
        case .page(let e):
            let cell = (tableView.makeView(withIdentifier: HistoryRowView.id, owner: nil) as? HistoryRowView) ?? HistoryRowView()
            cell.configure(title: PageTitle.clean(e.title) ?? e.displayHost, address: e.display, time: time.string(from: e.lastVisit))
            return cell
        }
    }

    var selectedEntries: [HistoryEntry] {
        table.selectedRowIndexes.compactMap { i -> HistoryEntry? in
            guard rows.indices.contains(i), case .page(let e) = rows[i] else { return nil }
            return e
        }
    }

    // MARK: Search field

    func controlTextDidChange(_ obj: Notification) { searchChanged(nil) }

    /// Typing, and the field's ⓧ (which clears it without a text change).
    @objc func searchChanged(_ sender: Any?) {
        // The field's action also follows each keystroke: one rebuild per change.
        if sender != nil, field.stringValue == searchedText { return }
        searchedText = field.stringValue
        reload()
        // VoiceOver hears what the search found, as the footer shows it
        // (the list itself changes silently): once typing pauses, and not
        // the same count twice in a row.
        lastAnnouncement = HistoryList.announcement(count: shownCount, query: field.stringValue, enabled: HistoryManager.shared.enabled)
        announceWork?.cancel()
        guard lastAnnouncement != nil else { spoken = nil; return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, let text = self.lastAnnouncement, text != self.spoken, self.window?.isVisible == true else { return }
            self.spoken = text
            NSAccessibility.post(element: self.window ?? NSApp as Any, notification: .announcementRequested,
                                 userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        }
        announceWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.announceDelay, execute: work)
    }

    static let announceDelay: TimeInterval = 0.4
    /// Pages listed now (not headers).
    private var shownCount: Int { rows.reduce(0) { if case .page = $1 { return $0 + 1 }; return $0 } }
    /// What the last search would say; `spoken`: what VoiceOver was last told.
    private(set) var lastAnnouncement: String?
    private(set) var spoken: String?
    private var announceWork: DispatchWorkItem?
    private var searchedText = ""

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown(_:)):
            // ↓ goes to the list, on its first page.
            guard let first = rows.firstIndex(where: { if case .page = $0 { return true }; return false }) else { return false }
            table.selectRowIndexes([first], byExtendingSelection: false)
            table.scrollRowToVisible(first)
            window?.makeFirstResponder(table)
            return true
        case #selector(NSResponder.insertNewline(_:)):
            // Return in the field opens the first page found.
            if selectedEntries.isEmpty, let first = rows.firstIndex(where: { if case .page = $0 { return true }; return false }) {
                table.selectRowIndexes([first], byExtendingSelection: false)
            }
            openSelected(nil)
            return true
        default: return false
        }
    }

    // MARK: Actions

    /// In new tabs of the front browser window (a new window if none), the
    /// last one in front, as History ▸ a page does but without replacing
    /// what that window shows.
    @objc func openSelected(_ sender: Any?) {
        // A context-menu item is always "in front"; Return and a double-click follow ⌘ / ⇧⌘.
        open(pages(for: sender), sender is NSMenuItem ? .newTabs(foreground: true) : Self.disposition(NSApp.currentEvent?.modifierFlags ?? []))
    }

    /// Open in New Window: one new normal window with the pages, in order.
    @objc func openInNewWindow(_ sender: Any?) { open(pages(for: sender), .newWindow) }

    /// ⌘ and ⇧⌘ from the event that asked, with Settings' "Switch to new tabs right away".
    static func disposition(_ flags: NSEvent.ModifierFlags) -> HistoryOpen.Disposition {
        // Exactly ⌘ or ⇧⌘, as for Return: with ⌥ or ⌃ as well it is a plain open.
        let flags = flags.intersection([.command, .shift, .option, .control])
        guard flags == .command || flags == [.command, .shift] else { return .newTabs(foreground: true) }
        return HistoryOpen.disposition(command: flags.contains(.command), shift: flags.contains(.shift),
                                switchToNewTabs: BrowserSettings.switchToNewTabs(in: AppSettings.defaults))
    }

    /// A context-menu item acts on its targets; keys act on the selection.
    private func pages(for sender: Any?) -> [HistoryEntry] { sender is NSMenuItem ? targets : selectedEntries }

    /// Double-click: only the page clicked (never a header or the empty area).
    @objc func openClicked(_ sender: Any?) {
        guard let e = entry(at: table.clickedRow) else { return }
        open([e], Self.disposition(NSApp.currentEvent?.modifierFlags ?? []))
    }

    private func entry(at row: Int) -> HistoryEntry? {
        guard rows.indices.contains(row), case .page(let e) = rows[row] else { return nil }
        return e
    }

    /// What a context-menu item acts on: the right-clicked page if it isn't
    /// selected (nothing if it is a header), else the selection.
    private var targets: [HistoryEntry] {
        let clicked = table.clickedRow
        if clicked >= 0, !table.selectedRowIndexes.contains(clicked) { return entry(at: clicked).map { [$0] } ?? [] }
        return selectedEntries
    }

    func open(_ entries: [HistoryEntry], _ how: HistoryOpen.Disposition) {
        let urls = Array(entries.compactMap { URL(string: $0.url) }.prefix(Self.maxOpen))
        guard !urls.isEmpty, let app = NSApp.delegate as? AppDelegate else { return }
        // The front normal window: these pages come from normal windows' history.
        var w = how == .newWindow ? nil : app.frontNormalWindow
        var fresh = false
        if w == nil || w?.window?.attachedSheet != nil {
            // Never private: these pages come from normal windows' history.
            let made = BrowserWindowController(initialURL: nil)
            app.show(made)
            w = made
            fresh = true
        }
        guard let w else { return }
        let blank = fresh ? w.current : nil
        switch how {
        case .newTabs(foreground: false):
            // Stays up to pick more, as Safari keeps a ⌘-clicked bookmark's
            // window where it is; unless a `user@` page asks first there.
            if w.openInBackgroundTabs(urls) { w.window?.makeKeyAndOrderFront(nil) } else { window?.makeKeyAndOrderFront(nil) }
        case .newTabs(foreground: true), .newWindow:
            for url in urls {
                w.addTab(url: nil)
                w.open(url, typed: true)
            }
            w.window?.makeKeyAndOrderFront(nil)
        }
        // A window made just for these pages keeps no empty start tab.
        if let blank, w.tabs.count > 1, blank.showsStartPage { w.close(blank, remember: false) }
    }

    /// Opening more pages than this at once is almost surely a slip.
    static let maxOpen = 20

    @objc func copyAddress(_ sender: Any?) {
        let urls = pages(for: sender).map(\.url)
        guard !urls.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(urls.joined(separator: "\n"), forType: .string)
    }

    /// ⌫: forgets the selected pages (and their sites' zoom with the last of
    /// them, as the address bar's ⇧⌫ does).
    @objc func deleteSelected(_ sender: Any?) {
        let gone = pages(for: sender)
        guard !gone.isEmpty else { return }
        let first = rows.firstIndex { if case .page(let e) = $0 { return e.url == gone[0].url }; return false } ?? 0
        HistoryManager.shared.remove(urls: gone.map(\.url))
        reload()
        // The selection moves to the page that took the first one's place.
        let next = rows.indices.dropFirst(min(first, rows.count)).first { if case .page = rows[$0] { return true }; return false }
            ?? rows.indices.last { if case .page = rows[$0] { return true }; return false }
        if let next { table.selectRowIndexes([next], byExtendingSelection: false) }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool { !targets.isEmpty }

    // MARK: Test aids

    var rowsForTest: [String] {
        rows.map { if case .header(let t) = $0 { return "header:\(t)" }; if case .page(let e) = $0 { return "page:\(PageTitle.clean(e.title) ?? e.displayHost)" }; return "" }
    }
    var emptyTextForTest: String? { empty.isHidden ? nil : empty.stringValue }
    var footerForTest: String { footer.stringValue }
}

/// Return opens (⌘-Return behind) and ⌫ deletes the selected pages.
final class HistoryTableView: NSTableView {
    weak var owner: HistoryWindowController?

    override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])
        // Return, Enter; with ⌘ behind the current tab, ⇧⌘ in front.
        if [36, 76].contains(event.keyCode), mods.isEmpty || mods == .command || mods == [.command, .shift], let owner {
            owner.open(owner.selectedEntries, HistoryWindowController.disposition(mods))
            return
        }
        if [51, 117].contains(event.keyCode), mods.isEmpty || mods == .command { owner?.deleteSelected(nil); return } // ⌫, ⌦, ⌘⌫
        super.keyDown(with: event)
    }
}

/// One page: its title, its address in grey, and the time of the last visit.
final class HistoryRowView: NSTableCellView {
    static let id = NSUserInterfaceItemIdentifier("historyRow")
    private let title = NSTextField(labelWithString: "")
    private let address = NSTextField(labelWithString: "")
    private let time = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        identifier = Self.id
        title.lineBreakMode = .byTruncatingTail
        address.lineBreakMode = .byTruncatingMiddle
        address.textColor = .secondaryLabelColor
        time.textColor = .secondaryLabelColor
        time.alignment = .right
        for f in [title, address, time] {
            f.translatesAutoresizingMaskIntoConstraints = false
            f.font = .systemFont(ofSize: NSFont.systemFontSize)
            addSubview(f)
        }
        title.setContentCompressionResistancePriority(.defaultLow - 1, for: .horizontal)
        address.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        time.setContentCompressionResistancePriority(.required, for: .horizontal)
        title.setContentHuggingPriority(.defaultLow - 1, for: .horizontal)
        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            title.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, multiplier: 0.55),
            address.leadingAnchor.constraint(equalTo: title.trailingAnchor, constant: 10),
            address.trailingAnchor.constraint(lessThanOrEqualTo: time.leadingAnchor, constant: -10),
            time.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            title.centerYAnchor.constraint(equalTo: centerYAnchor),
            address.centerYAnchor.constraint(equalTo: centerYAnchor),
            time.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        textField = title
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(title t: String, address a: String, time tm: String) {
        title.stringValue = t
        address.stringValue = a
        time.stringValue = tm
        setAccessibilityLabel("\(t), \(a), \(tm)")
    }
}
