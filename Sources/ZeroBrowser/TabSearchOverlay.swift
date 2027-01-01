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
///
/// Closing from the list: the highlighted or hovered row shows an X, and ⌘⌫
/// with the field empty closes the highlighted tab (never the tab in front of
/// this window: ⌘W does that). The closed tab shows up right away under Recently Closed. The list
/// stays live while it is up: a listed window's tab closed, opened, retitled or
/// put to sleep rebuilds the rows, keeping the query and the highlight.
final class TabSearchOverlay: NSVisualEffectView, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    enum Row {
        case header(String)
        case open(Tab, BrowserWindowController)
        case closed(Tab.Closed, BrowserWindowController)
        /// A closed window (normal windows only), shown by its tab that
        /// matched (the one in front with no query); Return reopens it whole.
        case closedWindow(ClosedWindow, Tab.Closed)

        /// Identity across rebuilds (nil for headers).
        var key: AnyHashable? {
            switch self {
            case .header: return nil
            case .open(let t, _): return AnyHashable(ObjectIdentifier(t))
            case .closed(let c, _): return AnyHashable(c.id)
            case .closedWindow(let w, _): return AnyHashable(w.id)
            }
        }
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
    private var placement: [NSLayoutConstraint] = []
    /// Test aid: the list's height constraints now active (one while shown).
    var heightConstraintsForTest: Int {
        constraints.filter { $0.isActive && $0.firstItem === self && $0.firstAttribute == .height && $0.secondItem == nil }.count
    }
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
        NotificationCenter.default.addObserver(self, selector: #selector(tabsChanged(_:)), name: .browserTabsChanged, object: nil)
    }

    deinit { NotificationCenter.default.removeObserver(self) }

    private var refreshQueued = false
    /// Test aid: rebuilds that followed a tab change.
    private(set) var refreshesForTest = 0

    /// A window's tabs changed: rebuild once this run loop turn ends, if that
    /// window is listed (another private window's changes are never looked at).
    @objc private func tabsChanged(_ n: Notification) {
        guard isShown, !refreshQueued else { return }
        // The closed-window list changed (posted by the app delegate): normal windows only.
        if n.object as? AppDelegate != nil { guard owner?.isPrivate == false else { return } }
        else { guard let w = n.object as? BrowserWindowController, scope.contains(where: { $0 === w }) else { return } }
        refreshQueued = true
        let generation = refreshGeneration
        DispatchQueue.main.async { [weak self] in
            // Already rebuilt since (a close from the list rebuilds at once);
            // a change after that rebuild queued its own turn.
            guard let self, self.refreshGeneration == generation else { return }
            self.refresh()
        }
    }
    private var refreshGeneration = 0

    /// Reads the tabs again and rebuilds the rows, keeping the query and the highlight.
    func refresh() {
        refreshGeneration += 1
        refreshQueued = false
        guard isShown else { return }
        refreshesForTest += 1
        collect()
        reload(keepingHighlight: true)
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
            // Our own size constraints outlive removeFromSuperview: dropped in
            // close(), or a second opening would fight the first one's height.
            placement = [
                topAnchor.constraint(equalTo: container.topAnchor, constant: 8),
                centerXAnchor.constraint(equalTo: container.centerXAnchor),
                w,
                widthAnchor.constraint(lessThanOrEqualTo: container.widthAnchor, constant: -24),
                h,
            ]
            NSLayoutConstraint.activate(placement)
        }
        field.stringValue = ""
        searchedText = ""
        spoken = nil
        announceWork?.cancel()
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
        announceWork?.cancel()
        announceWork = nil
        NSLayoutConstraint.deactivate(placement)
        placement = []
        heightConstraint = nil
        removeFromSuperview()
        rows = []
        scope = []
        openItems = []; byID = [:]; closedItems = []; closedByID = [:]; windowTabByID = [:]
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
    /// Each closed window's tabs, by tab id (matched like closed tabs, one row per window).
    private var windowTabByID: [UUID: (ClosedWindow, Tab.Closed)] = [:]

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
        windowTabByID = [:]
        for w in scope {
            for t in w.tabs where !t.closing {
                let id = ObjectIdentifier(t)
                byID[id] = Entry(tab: t, window: w)
                // The tab in front of this window: now; in front of another: just before.
                let active = t === w.current ? (w === owner ? now : now.addingTimeInterval(-1)) : t.lastActive
                openItems.append(.init(id: id, title: t.displayTitle, url: t.url, lastActive: active,
                                       group: Self.groupName(t.groupID.flatMap { w.tabGroups[$0] })))
            }
            for c in w.closedTabEntries {
                closedByID[c.id] = (c, Entry(tab: nil, window: w))
                closedItems.append(.init(id: c.id, title: PageTitle.clean(c.title) ?? c.url?.host ?? "Untitled",
                                         url: c.url, lastActive: c.closedAt, group: Self.groupName(c.group?.info)))
            }
        }
        // Closed normal windows: never listed in a private window. Only their
        // tabs are matched, not the tabs closed in them earlier (those come
        // back with the window, under ⇧⌘T there).
        guard !owner.isPrivate else { return }
        for cw in (NSApp.delegate as? AppDelegate)?.closedWindows.entries ?? [] {
            for c in cw.tabs {
                windowTabByID[c.id] = (cw, c)
                closedItems.append(.init(id: c.id, title: PageTitle.clean(c.title) ?? c.url?.host ?? "Untitled",
                                         url: c.url, lastActive: cw.closedAt, group: Self.groupName(c.group?.info)))
            }
        }
    }

    /// Rebuilds the rows for the text in the field.
    func reload(keepingHighlight: Bool = false) {
        guard let owner else { return }
        buildsForTest += 1
        let before = table.selectedRow
        let beforeKey = rows.indices.contains(before) ? rows[before].key : nil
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
        let ranked = TabSearch.rank(closedItems, query: query, limit: closedItems.count).map(\.id)
        let closed: [Row] = TabSearch.firstPerGroup(ranked, group: { windowTabByID[$0]?.0.id },
                                                    limit: empty ? Self.maxClosedEmpty : Self.maxClosedMatching)
            .compactMap { id in
                if let (cw, c) = windowTabByID[id] {
                    // No query: the window is shown by the tab that was in front.
                    let front = cw.tabs.indices.contains(cw.selected) ? cw.tabs[cw.selected] : c
                    return .closedWindow(cw, empty ? front : c)
                }
                guard let (c, e) = closedByID[id], let w = e.window else { return nil }
                return .closed(c, w)
            }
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
        if keepingHighlight, before >= 0 {
            pick = TabSearch.reselect(previous: beforeKey, at: before, in: rows.map(\.key))
        }
        if let pick {
            table.selectRowIndexes([pick], byExtendingSelection: false)
            // A background title change keeps the list where it was scrolled.
            if !(keepingHighlight && pick == before) { table.scrollRowToVisible(pick) }
        } else { table.deselectAll(nil) }
        let listHeight = rows.reduce(CGFloat(0)) { $0 + (isHeader($1) ? 26 : Self.rowHeight) }
        heightConstraint?.constant = 10 + 22 + 8 + 1 + min(listHeight, 420) + 4
    }

    private func isHeader(_ r: Row) -> Bool { if case .header = r { return true }; return false }
    func isPickable(_ i: Int) -> Bool { rows.indices.contains(i) && !isHeader(rows[i]) }

    /// Test aid: the visible rows as text ("open:Title", "closed:Title", "header:…").
    var rowsForTest: [String] {
        rows.map {
            switch $0 {
            case .header(let s): return "header:" + s
            case .open(let t, _): return "open:" + t.displayTitle
            case .closed(let c, _): return "closed:" + (PageTitle.clean(c.title) ?? "")
            case .closedWindow(let w, let c): return "closedwindow:\(w.tabs.count):" + (PageTitle.clean(c.title) ?? "")
            }
        }
    }
    var selectedRowForTest: Int { table.selectedRow }
    /// Test aid: what VoiceOver reads for a row (its title and detail line).
    func rowLabelForTest(_ i: Int) -> String? { tableView(table, viewFor: nil, row: i)?.accessibilityLabel() }

    // MARK: Picking

    /// Moves the highlight to the next pickable row (wrapping off neither end).
    func move(_ step: Int) {
        var i = table.selectedRow
        repeat { i += step } while rows.indices.contains(i) && !isPickable(i)
        guard isPickable(i) else { return }
        table.selectRowIndexes([i], byExtendingSelection: false)
        table.scrollRowToVisible(i)
    }

    /// The mouse event whose X click closed a tab: the table's own action for
    /// that same click is dropped (the rows under it have changed by then).
    private var closeClickTimestamp: TimeInterval?

    @objc private func rowClicked() {
        let i = table.clickedRow
        guard i >= 0 else { return }
        // A click on a row's X closes the tab; it never switches to or reopens a row too.
        if let t = closeClickTimestamp, NSApp.currentEvent?.timestamp == t { return }
        if let e = NSApp.currentEvent, e.window === window,
           let b = (table.view(atColumn: 0, row: i, makeIfNecessary: false) as? TabSearchCell)?.closeButton, !b.isHidden,
           b.bounds.contains(b.convert(e.locationInWindow, from: nil)) { return }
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
        case .closedWindow(let cw, _):
            guard !owner.isPrivate, let w = (NSApp.delegate as? AppDelegate)?.reopenClosedWindow(id: cw.id) else { NSSound.beep(); return }
            w.window?.makeFirstResponder(w.current?.liveWebView)
        }
    }

    /// The window an open row's tab is in now (Merge All Windows may have moved
    /// it), of this window's kind; nil if it is closed or closing.
    private func liveWindow(of tab: Tab) -> BrowserWindowController? {
        guard let owner, !tab.closing else { return nil }
        let windows = (NSApp.delegate as? AppDelegate)?.windows ?? [owner]
        let w = ([owner] + windows).first { w in w.isPrivate == owner.isPrivate && w.tabs.contains { $0 === tab } }
        if owner.isPrivate, w !== owner { return nil }
        return w
    }

    /// Whether row `i` can be closed from the list: an open tab, not the one in
    /// front of this window (⌘W closes that one, and the list with it).
    func canClose(_ i: Int) -> Bool {
        guard rows.indices.contains(i), case .open(let tab, _) = rows[i], let owner else { return false }
        return !(tab === owner.current) && liveWindow(of: tab) != nil
    }

    /// Closes row `i`'s tab in its window. It is remembered as ⌘W remembers
    /// it, so it shows up under Recently Closed in the rebuilt list. The list
    /// stays up, the query is kept, and the highlight moves to the row now in its
    /// place. Returns false (and beeps) if that row can't be closed.
    @discardableResult func closeTab(at i: Int) -> Bool {
        guard canClose(i), case .open(let tab, _) = rows[i], let w = liveWindow(of: tab) else { NSSound.beep(); return false }
        table.selectRowIndexes([i], byExtendingSelection: false)
        w.close(tab)
        refresh()
        // Clicking the X must not leave focus anywhere but the field.
        if let window, window.firstResponder !== field.currentEditor() { window.makeFirstResponder(field) }
        return true
    }

    @objc private func closeClicked(_ sender: NSButton) {
        closeClickTimestamp = NSApp.currentEvent?.timestamp
        let i = table.row(for: sender)
        if i >= 0 { closeTab(at: i) }
    }

    /// Test aid: the X button of row `i`, if it has one.
    func closeButtonForTest(_ i: Int) -> NSButton? {
        (table.view(atColumn: 0, row: i, makeIfNecessary: true) as? TabSearchCell)?.closeButton
    }
    /// Test aid: whether row `i` shows its X now.
    func closeShownForTest(_ i: Int) -> Bool {
        guard let b = closeButtonForTest(i) else { return false }
        return !b.isHidden
    }
    /// Test aid: the hover state of row `i` (as the mouse entering it sets it).
    func setHoverForTest(_ i: Int, _ on: Bool) {
        (table.rowView(atRow: i, makeIfNecessary: true) as? TabSearchRowView)?.hovering = on
    }

    /// Another window (or a minimized one) comes to the front for its tab.
    private func bringForward(_ w: BrowserWindowController) {
        guard let window = w.window else { return }
        if window.isMiniaturized { window.deminiaturize(nil) }
        if w !== owner { window.makeKeyAndOrderFront(nil) }
    }

    // MARK: Field

    func controlTextDidChange(_ obj: Notification) { searchChanged() }

    /// The field's action also follows each keystroke (and is all its ⓧ
    /// sends): one rebuild per change of text.
    @objc func fieldAction() {
        if field.stringValue == searchedText { return }
        searchChanged()
    }

    private func searchChanged() {
        searchedText = field.stringValue
        reload()
        announceCount()
    }

    /// VoiceOver hears what the search found, as the headers show it (the
    /// list itself changes silently): once typing pauses, not the same
    /// count twice in a row, nothing for an empty field. Only for typing: a
    /// background tab change that rebuilds the list says nothing.
    private func announceCount() {
        announceWork?.cancel()
        guard lastAnnouncement != nil else { spoken = nil; return }
        let work = DispatchWorkItem { [weak self] in
            // Counted when it is read out: a close from the list or a
            // background change in the meantime has rebuilt the rows.
            guard let self, self.isShown, let text = self.lastAnnouncement, text != self.spoken else { return }
            self.spoken = text
            self.announcementsForTest.append(text)
            NSAccessibility.post(element: self.window ?? NSApp as Any, notification: .announcementRequested,
                                 userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        }
        announceWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.announceDelay, execute: work)
    }

    static let announceDelay: TimeInterval = 0.4
    /// What the list would say now, as its headers show it; `spoken`: what
    /// VoiceOver was last told.
    var lastAnnouncement: String? {
        guard isShown else { return nil }
        let open = rows.filter { if case .open = $0 { return true }; return false }.count
        let closed = rows.filter { switch $0 { case .closed, .closedWindow: return true; default: return false } }.count
        return TabSearch.announcement(open: open, closed: closed, capped: open >= Self.maxOpen, query: field.stringValue)
    }
    private(set) var spoken: String?
    /// Test aid: every announcement posted, in order.
    var announcementsForTest: [String] = []
    private var announceWork: DispatchWorkItem?
    private var searchedText = ""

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
        // ⌘⌫ (Finder's "delete the selected item"): closes the highlighted tab,
        // once the field is empty. With text in it, it clears the text as usual.
        case #selector(NSResponder.deleteToBeginningOfLine(_:)):
            guard field.stringValue.isEmpty, isPickable(table.selectedRow) else { return false }
            closeTab(at: table.selectedRow)
            return true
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
            detail.append(Self.groupDetail(t.groupID.flatMap { w.tabGroups[$0] }, collapsedShown: true))
            if scope.count > 1, w !== owner, let n = scope.firstIndex(where: { $0 === w }) { detail.append("Window \(n + 1)") }
            if t === w.current, w === owner { detail.append("This tab") }
            if t.isPinned { detail.append("Pinned") }
            if t.isSuspended { detail.append("Asleep") }
            if t.isMuted { detail.append("Muted") } else if t.audio.isAudible { detail.append("Playing audio") }
            let cell = Self.twoLine(t.displayTitle, detail.filter { !$0.isEmpty }.joined(separator: " · "),
                                    symbol: t.isPrivate ? "eye.slash" : "macwindow")
            if canClose(row) { addClose(to: cell, title: t.displayTitle, tab: t) }
            return cell
        case .closed(let c, _):
            return Self.twoLine(PageTitle.clean(c.title) ?? c.url?.host ?? "Untitled",
                                [TabSearch.shownHost(c.url), Self.groupDetail(c.group?.info), "Closed"]
                                    .filter { !$0.isEmpty }.joined(separator: " · "),
                                symbol: "arrow.uturn.backward")
        case .closedWindow(let w, let c):
            let n = w.tabs.count
            return Self.twoLine(PageTitle.clean(c.title) ?? c.url?.host ?? "Untitled",
                                [TabSearch.shownHost(c.url), Self.groupDetail(c.group?.info), "Closed window, \(n) \(n == 1 ? "tab" : "tabs")"]
                                    .filter { !$0.isEmpty }.joined(separator: " · "),
                                symbol: "macwindow.on.rectangle")
        }
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { TabSearchRowView() }

    /// A tab group as the search matches it, the way its rows say it
    /// ("Group Work", "Blue group"), "" for none.
    static func groupName(_ info: SessionSnapshot.GroupEntry?) -> String { groupDetail(info) }

    /// A row's note for its group. `collapsedShown`: an open tab says its
    /// group is collapsed (a closed tab's group reopens open anyway).
    static func groupDetail(_ info: SessionSnapshot.GroupEntry?, collapsedShown: Bool = false) -> String {
        guard let info else { return "" }
        return TabSearch.groupDetail(name: info.name, color: info.color.menuTitle, collapsed: collapsedShown && info.collapsed)
    }

    /// The X at the row's trailing edge, shown on the highlighted or hovered row
    /// (TabSearchRowView), plus a VoiceOver "Close Tab" action on the row.
    private func addClose(to cell: TabSearchCell, title: String, tab: Tab) {
        let b = NSButton(image: NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: nil) ?? NSImage(),
                         target: self, action: #selector(closeClicked(_:)))
        b.isBordered = false
        b.imageScaling = .scaleProportionallyDown
        b.contentTintColor = .tertiaryLabelColor
        b.refusesFirstResponder = true
        b.toolTip = "Close Tab (⌘⌫)"
        b.setAccessibilityLabel("Close \(title)")
        b.isHidden = true
        b.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(b)
        cell.closeButton = b
        NSLayoutConstraint.activate([
            b.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -12),
            b.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            b.widthAnchor.constraint(equalToConstant: 16),
            b.heightAnchor.constraint(equalToConstant: 16),
        ])
        cell.trailingLimit?.constant = -36 // the title truncates before the X
        cell.setAccessibilityCustomActions([NSAccessibilityCustomAction(name: "Close Tab") { [weak self, weak tab] in
            guard let self, let tab, let i = self.rows.firstIndex(where: { if case .open(let t, _) = $0 { return t === tab }; return false })
            else { return false }
            return self.closeTab(at: i)
        }])
    }

    private static func twoLine(_ title: String, _ detail: String, symbol: String) -> TabSearchCell {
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

    private static func cell(_ views: [NSView], inset: CGFloat) -> TabSearchCell {
        let cell = TabSearchCell()
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.spacing = 8
        stack.alignment = .centerY
        stack.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(stack)
        let trailing = stack.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -inset)
        cell.trailingLimit = trailing
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: inset),
            trailing,
            stack.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }
}

/// A Search Tabs row's content, with its X for an open tab that can be closed.
final class TabSearchCell: NSTableCellView {
    var closeButton: NSButton?
    var trailingLimit: NSLayoutConstraint?
}

/// Shows its cell's X while the row is highlighted or under the mouse, as
/// Chrome's tab search does, so the other rows stay uncluttered.
final class TabSearchRowView: NSTableRowView {
    var hovering = false { didSet { sync() } }
    override var isSelected: Bool { didSet { sync() } }
    private var area: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let a = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(a)
        area = a
    }
    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func didAddSubview(_ subview: NSView) { super.didAddSubview(subview); sync() }

    private func sync() {
        for case let cell as TabSearchCell in subviews { cell.closeButton?.isHidden = !(hovering || isSelected) }
    }
}

extension Notification.Name {
    /// A window's tab strip was redrawn: a tab opened, closed, moved, slept or
    /// changed title. The object is the BrowserWindowController.
    static let browserTabsChanged = Notification.Name("ZeroBrowserTabsChanged")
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
