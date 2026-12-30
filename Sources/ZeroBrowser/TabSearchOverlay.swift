import AppKit
import BrowserCore

/// Search Tabs (⇧⌘A, Window ▸ Search Tabs…), as in Chrome: a search field
/// over the page with the open tabs, most recently used first, then
/// "Recently Closed". Typing filters on each tab's title and address
/// (TabSearch). ↑/↓ highlight, Return or a click switches to the tab
/// (bringing its window forward) or reopens the closed one. Escape, a click
/// outside, or ⇧⌘A again closes the list.
///
/// A normal window lists every normal window's tabs. A private window lists only its
/// own, and no window ever lists another's private tabs. The list reads what the
/// tab strip shows, with no page script run and no sleeping tab woken.
final class TabSearchOverlay: NSVisualEffectView, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    enum Row {
        case header(String)
        case open(Tab, BrowserWindowController)
        case closed(Tab.Closed, BrowserWindowController)
    }

    /// Most open tabs listed (the rest are a word away), and closed ones.
    static let maxOpen = 200
    static let maxClosedEmpty = 5
    static let maxClosedMatching = 10
    static let width: CGFloat = 520
    static let rowHeight: CGFloat = 40

    private weak var owner: BrowserWindowController?
    let field = NSSearchField()
    let table = NSTableView()
    private let scroll = NSScrollView()
    private var heightConstraint: NSLayoutConstraint?
    private(set) var rows: [Row] = []
    /// Where focus goes back on Escape.
    private weak var previousResponder: NSResponder?
    private var mouseMonitor: Any?
    /// The windows listed, in order ("Window 2" in a row's detail).
    private var scope: [BrowserWindowController] = []
    /// Test aid: how many times rows were built.
    private(set) var buildsForTest = 0

    init(owner: BrowserWindowController) {
        self.owner = owner
        super.init(frame: .zero)
        material = .popover
        blendingMode = .withinWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true
        layer?.borderWidth = 0.5
        layer?.borderColor = NSColor.separatorColor.cgColor
        setAccessibilityRole(.group)
        setAccessibilityLabel("Search Tabs")

        field.placeholderString = "Search Tabs"
        field.delegate = self
        field.sendsSearchStringImmediately = true
        // The clear (x) button sends the action, not a text change.
        field.target = self
        field.action = #selector(fieldAction)
        field.focusRingType = .none
        field.translatesAutoresizingMaskIntoConstraints = false

        let column = NSTableColumn(identifier: .init("tab"))
        table.addTableColumn(column)
        table.headerView = nil
        table.rowHeight = Self.rowHeight
        table.intercellSpacing = NSSize(width: 0, height: 0)
        table.backgroundColor = .clear
        table.style = .plain
        table.selectionHighlightStyle = .regular
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(rowClicked)
        table.refusesFirstResponder = true
        table.setAccessibilityLabel("Tabs")
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false

        let line = NSBox()
        line.boxType = .separator
        line.translatesAutoresizingMaskIntoConstraints = false
        for v in [field, line, scroll] as [NSView] { addSubview(v) }
        NSLayoutConstraint.activate([
            field.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            field.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            field.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            line.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 8),
            line.leadingAnchor.constraint(equalTo: leadingAnchor),
            line.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.topAnchor.constraint(equalTo: line.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    var isShown: Bool { superview != nil }

    /// Shows the list over `container` (the page area), focused, all tabs listed.
    func show(over container: NSView, in content: NSView) {
        guard let window = content.window else { return }
        // Typing in the address bar: the responder is the shared field
        // editor, which our field takes; remember the address field itself.
        let r = window.firstResponder
        previousResponder = (r as? NSTextView).flatMap { $0.isFieldEditor ? $0.delegate as? NSView : nil } ?? r
        if superview == nil {
            translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(self, positioned: .above, relativeTo: nil)
            let h = heightAnchor.constraint(equalToConstant: 100)
            heightConstraint = h
            let w = widthAnchor.constraint(equalToConstant: Self.width)
            w.priority = .defaultHigh
            NSLayoutConstraint.activate([
                topAnchor.constraint(equalTo: container.topAnchor, constant: 8),
                centerXAnchor.constraint(equalTo: container.centerXAnchor),
                w,
                widthAnchor.constraint(lessThanOrEqualTo: container.widthAnchor, constant: -24),
                h,
            ])
        }
        field.stringValue = ""
        collect()
        reload()
        window.makeFirstResponder(field)
        mouseMonitor = mouseMonitor ?? NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, self.isShown, event.window === self.window else { return event }
            let p = self.convert(event.locationInWindow, from: nil)
            if !self.bounds.contains(p) { self.close(restoreFocus: false) }
            return event
        }
    }

    /// Closes the list. `restoreFocus`: focus goes back where it was (Escape).
    func close(restoreFocus: Bool = false) {
        guard isShown else { return }
        if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
        mouseMonitor = nil
        let window = self.window
        let back = previousResponder
        removeFromSuperview()
        rows = []
        scope = []
        openItems = []; byID = [:]; closedItems = []; closedByID = [:]
        table.reloadData()
        if restoreFocus, let window {
            if let v = back as? NSView, v.window === window { window.makeFirstResponder(v) }
            else { window.makeFirstResponder(owner?.current?.liveWebView) }
        }
    }

    // MARK: Rows

    /// The tabs as the search sees them, taken when the list opens (it
    /// closes when another tab comes to the front). Weak, so a tab closed
    /// meanwhile is simply skipped.
    private struct Entry { weak var tab: Tab?; weak var window: BrowserWindowController? }
    private var openItems: [TabSearch.Item<ObjectIdentifier>] = []
    private var byID: [ObjectIdentifier: Entry] = [:]
    private var closedItems: [TabSearch.Item<UUID>] = []
    private var closedByID: [UUID: (Tab.Closed, Entry)] = [:]

    /// Reads every listed window's tabs and closed tabs.
    private func collect() {
        guard let owner else { return }
        let all = (NSApp.delegate as? AppDelegate)?.windows ?? [owner]
        scope = TabSearch.scope(from: owner, isPrivate: \.isPrivate, all: all, same: { $0 === $1 })
        let now = Date()
        openItems = []
        byID = [:]
        closedItems = []
        closedByID = [:]
        for w in scope {
            for t in w.tabs where !t.closing {
                let id = ObjectIdentifier(t)
                byID[id] = Entry(tab: t, window: w)
                // The tab in front of this window: now; in front of another: just before.
                let active = t === w.current ? (w === owner ? now : now.addingTimeInterval(-1)) : t.lastActive
                openItems.append(.init(id: id, title: t.displayTitle, url: t.url, lastActive: active))
            }
            for c in w.closedTabEntries {
                closedByID[c.id] = (c, Entry(tab: nil, window: w))
                closedItems.append(.init(id: c.id, title: PageTitle.clean(c.title) ?? c.url?.host ?? "Untitled",
                                         url: c.url, lastActive: c.closedAt))
            }
        }
    }

    /// Rebuilds the rows for the text in the field.
    func reload() {
        guard let owner else { return }
        buildsForTest += 1
        let query = field.stringValue
        let empty = TabSearch.words(query).isEmpty
        var out: [Row] = []
        let open: [Row] = TabSearch.rank(openItems, query: query, limit: Self.maxOpen).compactMap {
            guard let e = byID[$0.id], let t = e.tab, let w = e.window, !t.closing else { return nil }
            return .open(t, w)
        }
        if !open.isEmpty {
            let count = open.count >= Self.maxOpen ? "\(Self.maxOpen)+" : "\(open.count)"
            out.append(.header(empty ? "Open Tabs" : "Open Tabs (\(count))"))
            out += open
        }
        let closed: [Row] = TabSearch.rank(closedItems, query: query, limit: empty ? Self.maxClosedEmpty : Self.maxClosedMatching)
            .compactMap { guard let (c, e) = closedByID[$0.id], let w = e.window else { return nil }; return .closed(c, w) }
        if !closed.isEmpty {
            out.append(.header("Recently Closed"))
            out += closed
        }
        if out.isEmpty { out.append(.header("No tabs match “\(String(query.prefix(60)))”")) }
        rows = out
        table.reloadData()
        // Empty query: the tab you were on before this one, as ⌘Tab does for apps.
        let firstPickable = rows.indices.filter { isPickable($0) }
        var pick = firstPickable.first
        if empty, case .open(let t, _)? = pick.map({ rows[$0] }), t === owner.current, firstPickable.count > 1 { pick = firstPickable[1] }
        if let pick { table.selectRowIndexes([pick], byExtendingSelection: false); table.scrollRowToVisible(pick) }
        else { table.deselectAll(nil) }
        let listHeight = rows.reduce(CGFloat(0)) { $0 + (isHeader($1) ? 26 : Self.rowHeight) }
        heightConstraint?.constant = 10 + 22 + 8 + 1 + min(listHeight, 420) + 4
    }

    private func isHeader(_ r: Row) -> Bool { if case .header = r { return true }; return false }
    private func isPickable(_ i: Int) -> Bool { rows.indices.contains(i) && !isHeader(rows[i]) }

    /// Test aid: the visible rows as text ("open:Title", "closed:Title", "header:…").
    var rowsForTest: [String] {
        rows.map {
            switch $0 {
            case .header(let s): return "header:" + s
            case .open(let t, _): return "open:" + t.displayTitle
            case .closed(let c, _): return "closed:" + (PageTitle.clean(c.title) ?? "")
            }
        }
    }
    var selectedRowForTest: Int { table.selectedRow }

    // MARK: Picking

    /// Moves the highlight to the next pickable row (wrapping off neither end).
    func move(_ step: Int) {
        var i = table.selectedRow
        repeat { i += step } while rows.indices.contains(i) && !isPickable(i)
        guard isPickable(i) else { return }
        table.selectRowIndexes([i], byExtendingSelection: false)
        table.scrollRowToVisible(i)
    }

    @objc private func rowClicked() {
        let i = table.clickedRow
        if isPickable(i) { pick(i) }
    }

    /// Switches to the row's tab, or reopens its closed tab, in its window.
    func pick(_ i: Int) {
        guard isPickable(i), let owner else { return }
        let row = rows[i]
        close()
        let windows = (NSApp.delegate as? AppDelegate)?.windows ?? [owner]
        switch row {
        case .header: return
        case .open(let tab, _):
            // Wherever the tab is now (Merge All Windows may have moved it),
            // in the same kind of window; closed or closing: nothing to switch to.
            let here = ([owner] + windows).first { w in w.isPrivate == owner.isPrivate && w.tabs.contains { $0 === tab } }
            guard let w = here, !tab.closing, owner.isPrivate ? w === owner : true else { NSSound.beep(); return }
            bringForward(w)
            if w.current !== tab { w.select(tab) }
            w.window?.makeFirstResponder(tab.liveWebView)
        case .closed(let c, let w):
            guard windows.contains(where: { $0 === w }) || w === owner, let tab = w.reopenClosedTab(id: c.id) else { NSSound.beep(); return }
            bringForward(w)
            w.window?.makeFirstResponder(tab.liveWebView)
        }
    }

    /// Another window (or a minimized one) comes to the front for its tab.
    private func bringForward(_ w: BrowserWindowController) {
        guard let window = w.window else { return }
        if window.isMiniaturized { window.deminiaturize(nil) }
        if w !== owner { window.makeKeyAndOrderFront(nil) }
    }

    // MARK: Field

    func controlTextDidChange(_ obj: Notification) { reload() }
    /// The clear button (and Return, already handled): the list follows the field.
    @objc func fieldAction() { reload() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown(_:)): move(1); return true
        case #selector(NSResponder.moveUp(_:)): move(-1); return true
        // Tab must not move focus to the address bar behind the list.
        case #selector(NSResponder.insertTab(_:)): move(1); return true
        case #selector(NSResponder.insertBacktab(_:)): move(-1); return true
        case #selector(NSResponder.insertNewline(_:)):
            if isPickable(table.selectedRow) { pick(table.selectedRow) } else { NSSound.beep() }
            return true
        case #selector(NSResponder.cancelOperation(_:)): close(restoreFocus: true); return true
        default: return false
        }
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool { rows.indices.contains(row) && isHeader(rows[row]) }
    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { isPickable(row) }
    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        rows.indices.contains(row) && isHeader(rows[row]) ? 26 : Self.rowHeight
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard rows.indices.contains(row) else { return nil }
        switch rows[row] {
        case .header(let s):
            let l = NSTextField(labelWithString: s)
            l.font = .systemFont(ofSize: 11, weight: .semibold)
            l.textColor = .secondaryLabelColor
            return Self.cell([l], inset: 12)
        case .open(let t, let w):
            var detail = [TabSearch.shownHost(t.url)]
            if scope.count > 1, w !== owner, let n = scope.firstIndex(where: { $0 === w }) { detail.append("Window \(n + 1)") }
            if t === w.current, w === owner { detail.append("This tab") }
            if t.isPinned { detail.append("Pinned") }
            if t.isSuspended { detail.append("Asleep") }
            if t.isMuted { detail.append("Muted") } else if t.audio.isAudible { detail.append("Playing audio") }
            return Self.twoLine(t.displayTitle, detail.filter { !$0.isEmpty }.joined(separator: " · "),
                                symbol: t.isPrivate ? "eye.slash" : "macwindow")
        case .closed(let c, _):
            return Self.twoLine(PageTitle.clean(c.title) ?? c.url?.host ?? "Untitled",
                                [TabSearch.shownHost(c.url), "Closed"].filter { !$0.isEmpty }.joined(separator: " · "),
                                symbol: "arrow.uturn.backward")
        }
    }

    private static func twoLine(_ title: String, _ detail: String, symbol: String) -> NSView {
        let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
        icon.contentTintColor = .secondaryLabelColor
        icon.setContentHuggingPriority(.required, for: .horizontal)
        let t = NSTextField(labelWithString: title)
        t.font = .systemFont(ofSize: 13)
        t.lineBreakMode = .byTruncatingTail
        t.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let d = NSTextField(labelWithString: detail)
        d.font = .systemFont(ofSize: 11)
        d.textColor = .secondaryLabelColor
        d.lineBreakMode = .byTruncatingTail
        d.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let text = NSStackView(views: [t, d])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 1
        let cell = cell([icon, text], inset: 12)
        cell.setAccessibilityLabel(detail.isEmpty ? title : "\(title), \(detail)")
        return cell
    }

    private static func cell(_ views: [NSView], inset: CGFloat) -> NSTableCellView {
        let cell = NSTableCellView()
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.spacing = 8
        stack.alignment = .centerY
        stack.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: inset),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -inset),
            stack.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }
}

extension BrowserWindowController {
    /// ⇧⌘A: shows Search Tabs over this window, or closes it if it is up.
    @objc func searchTabs(_ sender: Any?) {
        if let s = tabSearch, s.isShown { s.close(restoreFocus: true); return }
        guard let content = window?.contentView else { return }
        suggestions.close()
        let s = tabSearch ?? TabSearchOverlay(owner: self)
        tabSearch = s
        s.show(over: webContainer, in: content)
    }
}
