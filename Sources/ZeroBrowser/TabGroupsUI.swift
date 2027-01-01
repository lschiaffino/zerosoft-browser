import AppKit
import BrowserCore

/// Tab groups, as in Chrome and Edge: right-click a tab ▸ Add Tab to New
/// Group (or to an existing one). A group is a run of tabs with a colored
/// chip before them (its name, or just its color) and a line of its color
/// under each tab (a bar at a column row's left). Click the chip for
/// Collapse / Expand, Rename Group…, its color, Ungroup and Close Group;
/// a click on the chip collapses or expands it, as in Chrome and Firefox
/// (a collapsed group hides its tabs but the one in front, and its chip
/// says how many it holds). Dragging a tab into
/// the middle of a group adds it; dragging it out takes it out. Pinned
/// tabs are never grouped. Groups are saved with the session. The rules
/// themselves are `BrowserCore.TabGroups`.
extension BrowserWindowController {
    /// The groups' rules on the current order (run on every render): no
    /// pinned tab in a group, each group in one run, empty groups gone.
    func normalizeTabGroups() {
        let norm = TabGroups.normalized(tabs.map(\.groupID), pinned: tabs.map(\.isPinned), known: Set(tabGroups.keys))
        for (t, g) in zip(tabs, norm) where t.groupID != g { t.groupID = g }
        let used = Set(norm.compactMap { $0 })
        // Mid-drag, the dragged tab's own group is kept even while empty (its
        // only tab passing through another group gets it back past the edge).
        for id in tabGroups.keys where !used.contains(id) && id != draggedTabStartGroup?.group { tabGroups[id] = nil }
    }

    /// A tab just placed in this window: between two tabs of one group, it
    /// joins it; a tab a page opened (`openedFrom`, its opener here) also
    /// joins its opener's group at that group's edge (`TabGroups.groupForOpened`,
    /// as in Chrome and Firefox). A collapsed group it joins opens, so the
    /// new tab is seen (a link from the group's tab in front, a reopened tab),
    /// but not for a tab a page opened from a tab that isn't in front (a
    /// site allowed pop-ups, a timer): no click, so it stays in the
    /// collapsed group rather than a page opening it again and again.
    func joinGroupOnArrival(_ tab: Tab, openedFrom opener: Tab? = nil) {
        guard let i = tabs.firstIndex(where: { $0 === tab }) else { return }
        let o = opener.flatMap { op in tabs.firstIndex { $0 === op } }
        tab.groupID = TabGroups.groupForOpened(tabs.map(\.groupID), at: i, opener: o)
        let unasked = opener != nil && opener !== current
        if let g = tab.groupID, tabGroups[g]?.collapsed == true, !unasked { tabGroups[g]?.collapsed = false }
    }

    /// A tab as Reopen Closed Tab / Window keeps it: with its group, so it comes back into it.
    func closedEntry(_ tab: Tab, index: Int) -> Tab.Closed {
        var entry = tab.closedSnapshot(index: index)
        if let g = tab.groupID, let info = tabGroups[g] { entry.group = Tab.ClosedGroup(id: g, info: info) }
        return entry
    }

    /// A reopened tab, just placed at its old index: it goes back into
    /// its group (`TabGroups.reopenPlace`). A group that is gone comes back
    /// with its name and color; either way it is open, so the tab is seen.
    func returnToGroup(_ tab: Tab, _ group: Tab.ClosedGroup) {
        guard let i = tabs.firstIndex(where: { $0 === tab }) else { return }
        var rest = tabs.map(\.groupID)
        rest.remove(at: i)
        placeTabForGroup(from: i, to: TabGroups.reopenPlace(rest, at: i, own: group.id))
        tab.groupID = group.id
        var info = rest.contains(group.id) ? (tabGroups[group.id] ?? group.info) : group.info
        info.collapsed = false
        tabGroups[group.id] = info
    }

    static func color(_ c: TabGroupColor) -> NSColor {
        switch c {
        case .grey: return .systemGray
        case .blue: return .systemBlue
        case .red: return .systemRed
        case .yellow: return .systemYellow
        case .green: return .systemGreen
        case .pink: return .systemPink
        case .purple: return .systemPurple
        case .cyan: return .systemTeal
        case .orange: return .systemOrange
        }
    }

    /// What VoiceOver and the chip's tooltip call a group.
    static func groupTitle(_ info: SessionSnapshot.GroupEntry) -> String {
        info.name.isEmpty ? "\(info.color.menuTitle) group" : info.name
    }

    func groupTabCount(_ id: UUID) -> Int { tabs.filter { $0.groupID == id }.count }

    /// Which tabs are hidden by a collapsed group (`TabGroups.hidden`):
    /// the tab in front never is (`noFront`: as if no tab were in front,
    /// for picking one after the front tab closes).
    func hiddenTabs(noFront: Bool = false) -> [Bool] {
        let front = noFront ? nil : tabs.firstIndex { $0 === current }
        return TabGroups.hidden(tabs.map(\.groupID), collapsed: collapsedGroupIDs, current: front)
    }

    var collapsedGroupIDs: Set<UUID> { Set(tabGroups.filter { $0.value.collapsed }.keys) }

    func addGroupChip(_ id: UUID, _ info: SessionSnapshot.GroupEntry) {
        let n = groupTabCount(id)
        let chip = TabGroupChip(id: id, info: info, count: n, compact: tabAxis == .vertical && tabColumnCompact, controller: self)
        chip.setAccessibilityLabel("Tab group: \(Self.groupTitle(info)), \(n) \(n == 1 ? "tab" : "tabs")\(info.collapsed ? ", collapsed" : "")")
        chip.toolTip = "\(Self.groupTitle(info)) — click to \(info.collapsed ? "expand" : "collapse"), Control-click for the group's menu"
        tabStrip.addArrangedSubview(chip)
    }

    func markGroup(_ b: TabButton, _ tab: Tab) {
        guard let g = tab.groupID, let info = tabGroups[g] else { return }
        b.groupColor = Self.color(info.color)
        b.groupMarkVertical = tabAxis == .vertical
        let base = b.accessibilityLabel() ?? tab.displayTitle
        b.setAccessibilityLabel("\(base.isEmpty ? tab.displayTitle : base), in group \(Self.groupTitle(info))")
    }

    // MARK: Actions (also what the tests drive)

    /// Add Tab to New Group: the tab is its first tab, where it is; the
    /// next unused color, no name.
    @discardableResult
    func addToNewGroup(_ tab: Tab) -> UUID? {
        guard !tab.isPinned, tabs.contains(where: { $0 === tab }) else { return nil }
        let id = UUID()
        tabGroups[id] = SessionSnapshot.GroupEntry(name: "", color: TabGroups.nextColor(used: tabGroups.values.map(\.color)))
        tab.groupID = id
        // Taken out of the middle of another group: it goes to that group's end first.
        if let i = tabs.firstIndex(where: { $0 === tab }), i + 1 < tabs.count, i > 0,
           let left = tabs[i - 1].groupID, left == tabs[i + 1].groupID {
            moveOutOfRun(tab, group: left)
        }
        renderTabs()
        return id
    }

    /// Add Tab to Group ▸ a group: the tab moves to the end of that group.
    func addTab(_ tab: Tab, toGroup id: UUID) {
        guard !tab.isPinned, tabGroups[id] != nil, let i = tabs.firstIndex(where: { $0 === tab }), tab.groupID != id,
              let dest = TabGroups.destinationToJoin(tabs.map(\.groupID), moving: i, group: id) else { return }
        placeTabForGroup(from: i, to: dest)
        tab.groupID = id
        // Into a collapsed group: it opens (as in Chrome), so the tab doesn't just vanish.
        tabGroups[id]?.collapsed = false
        renderTabs()
    }

    /// New Tab in Group (Chrome's "New tab in group", Firefox's "New Tab in
    /// Group"): a new tab at the group's end, in front, with the address
    /// field ready to type in, as ⌘T. A collapsed group opens.
    @discardableResult
    func newTab(inGroup id: UUID) -> Tab? {
        guard tabGroups[id] != nil, let at = TabGroups.newTabPlace(tabs.map(\.groupID), group: id) else { return nil }
        // Opened the way Expand Group does, so VoiceOver hears it too.
        setGroupCollapsed(id, false)
        let tab = makeTab(selecting: false, at: at)
        tab.groupID = id
        select(tab)
        tab.load(nil)
        focusAddressBar(nil)
        return tab
    }

    /// Remove from Group: the tab leaves it, moved past the group's end
    /// when it was in the middle (so the group stays one run).
    func removeFromGroup(_ tab: Tab) {
        guard let g = tab.groupID else { return }
        tab.groupID = nil
        moveOutOfRun(tab, group: g)
        renderTabs()
    }

    private func moveOutOfRun(_ tab: Tab, group g: UUID) {
        guard let i = tabs.firstIndex(where: { $0 === tab }), let last = tabs.lastIndex(where: { $0 !== tab && $0.groupID == g }),
              last > i, let first = tabs.firstIndex(where: { $0 !== tab && $0.groupID == g }), first < i else { return }
        placeTabForGroup(from: i, to: last) // just after the group's last tab
    }

    func renameGroup(_ id: UUID, to name: String) {
        guard tabGroups[id] != nil else { return }
        tabGroups[id]?.name = TabGroups.cleanName(name)
        renderTabs()
    }

    func setGroupColor(_ id: UUID, _ color: TabGroupColor) {
        guard tabGroups[id] != nil else { return }
        tabGroups[id]?.color = color
        renderTabs()
    }

    /// Collapse Group: its tabs leave the strip (the one in front stays
    /// until another tab comes to the front); Expand Group brings them back.
    func setGroupCollapsed(_ id: UUID, _ collapsed: Bool) {
        guard tabGroups[id] != nil, tabGroups[id]?.collapsed != collapsed else { return }
        let hadFocus = (window?.firstResponder as? TabGroupChip)?.id == id
        tabGroups[id]?.collapsed = collapsed
        renderTabs()
        // The chip VoiceOver (or keyboard focus) was on was rebuilt: point it at the new one.
        if let chip = tabStrip.arrangedSubviews.first(where: { ($0 as? TabGroupChip)?.id == id }) {
            if hadFocus { window?.makeFirstResponder(chip) }
            NSAccessibility.post(element: chip, notification: .layoutChanged, userInfo: [.uiElements: [chip]])
        }
        let n = groupTabCount(id)
        NSAccessibility.post(element: window ?? NSApp as Any, notification: .announcementRequested, userInfo: [
            .announcement: collapsed ? "Group collapsed, \(n) \(n == 1 ? "tab" : "tabs")" : "Group expanded",
            .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }

    func toggleGroupCollapsed(_ id: UUID) {
        guard let info = tabGroups[id] else { return }
        setGroupCollapsed(id, !info.collapsed)
    }

    /// Move Group to New Window, as in Chrome and Firefox: its tabs move
    /// live (pages keep running, as Move Tab to New Window), in order, with
    /// the group's name, color and collapsed state. Not when the group is
    /// all the window has (Firefox greys it out too), nor from a private
    /// window (its tabs share its own store).
    func canMoveGroupToNewWindow(_ id: UUID) -> Bool {
        let members = tabs.filter { $0.groupID == id }
        // A tab left behind that isn't closing (a pop-up its page closes would leave an empty window).
        return !members.isEmpty && tabs.contains { $0.groupID != id && !$0.closing } && members.allSatisfy(canMoveToNewWindow)
    }

    @discardableResult
    func moveGroupToNewWindow(_ id: UUID) -> BrowserWindowController? {
        guard let info = tabGroups[id], canMoveGroupToNewWindow(id) else { NSSound.beep(); return nil }
        let members = tabs.filter { $0.groupID == id }
        let front = members.first { $0 === current } ?? members[0]
        // The tab in front here leaves with the group: first show the one
        // next to the group (never a member, which would wake and then leave).
        if members.contains(where: { $0 === current }),
           let pick = TabGroups.frontAfterGroupLeaves(tabs.map(\.groupID), group: id, hidden: hiddenTabs(noFront: true)) {
            select(tabs[pick])
            // Its page's question came up as a sheet: nothing moves (none of the group is split off).
            guard window?.attachedSheet == nil else { NSSound.beep(); return nil }
        }
        // A new id: the group here is gone, the one there is its own.
        let group = Tab.ClosedGroup(id: UUID(), info: info)
        // Nothing is selected there until all have moved: a tab's sheet
        // there (an HTTP or sign-in question) would stop the other moves.
        guard let wc = moveToNewWindow(members[0], select: false) else { return nil }
        wc.takeGroup(members[0], group)
        for t in members.dropFirst() { move(t, to: wc, select: false, group: group) }
        wc.select(front)
        wc.renderTabs()
        return wc
    }

    /// Ungroup: the tabs stay where they are, in no group.
    func ungroup(_ id: UUID) {
        for t in tabs where t.groupID == id { t.groupID = nil }
        tabGroups[id] = nil
        renderTabs()
    }

    /// Close Group: closes its tabs. One ⇧⌘T brings the whole group back,
    /// as in Chrome; each tab can also be reopened on its own from History
    /// ▸ Recently Closed or Search Tabs, back into the group.
    func closeGroup(_ id: UUID) {
        let members = tabs.filter { $0.groupID == id }
        let batch = UUID()
        // The tab in front, if it's in the group, goes last: no other member flashes up.
        for t in members.filter({ $0 !== current }) + members.filter({ $0 === current }) { close(t, batch: batch) }
    }

    // MARK: Menus

    /// The tab menu's group items, after Pin Tab.
    func addGroupItems(to menu: NSMenu, for tab: Tab) {
        let others = groupsInOrder().filter { $0 != tab.groupID }
        let new = menu.addItem(withTitle: "Add Tab to New Group", action: #selector(tabMenuAddToNewGroup(_:)), keyEquivalent: "")
        new.target = self
        new.representedObject = tab
        new.isEnabled = !tab.isPinned
        if !others.isEmpty {
            let into = menu.addItem(withTitle: "Add Tab to Group", action: nil, keyEquivalent: "")
            let list = NSMenu(title: "Add Tab to Group")
            for id in others {
                guard let info = tabGroups[id] else { continue }
                let item = list.addItem(withTitle: Self.groupTitle(info), action: #selector(tabMenuAddToGroup(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = TabGroupChoice(tab: tab, group: id)
                item.image = Self.swatch(info.color)
            }
            into.submenu = list
            into.isEnabled = !tab.isPinned
        }
        if tab.groupID != nil {
            let out = menu.addItem(withTitle: "Remove from Group", action: #selector(tabMenuRemoveFromGroup(_:)), keyEquivalent: "")
            out.target = self
            out.representedObject = tab
        }
    }

    /// The window's groups, in tab order.
    func groupsInOrder() -> [UUID] {
        var out: [UUID] = []
        for t in tabs { if let g = t.groupID, tabGroups[g] != nil, !out.contains(g) { out.append(g) } }
        return out
    }

    /// The chip's menu: Collapse / Expand, New Tab in Group, Rename Group…,
    /// the colors, Move Group to New Window, Ungroup, Close Group.
    func groupMenu(for id: UUID) -> NSMenu {
        let menu = NSMenu(title: "Tab Group")
        menu.autoenablesItems = false
        let box = TabGroupChoice(tab: nil, group: id)
        func add(_ title: String, _ action: Selector) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = box
        }
        add(tabGroups[id]?.collapsed == true ? "Expand Group" : "Collapse Group", #selector(groupMenuToggleCollapsed(_:)))
        add("New Tab in Group", #selector(groupMenuNewTab(_:)))
        add("Rename Group…", #selector(groupMenuRename(_:)))
        menu.addItem(.separator())
        for c in TabGroupColor.allCases {
            let item = menu.addItem(withTitle: c.menuTitle, action: #selector(groupMenuColor(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = TabGroupChoice(tab: nil, group: id, color: c)
            item.image = Self.swatch(c)
            item.state = tabGroups[id]?.color == c ? .on : .off
        }
        menu.addItem(.separator())
        add("Move Group to New Window", #selector(groupMenuMoveToNewWindow(_:)))
        menu.items.last?.isEnabled = canMoveGroupToNewWindow(id)
        add("Ungroup", #selector(groupMenuUngroup(_:)))
        add("Close Group", #selector(groupMenuClose(_:)))
        return menu
    }

    static func swatch(_ c: TabGroupColor) -> NSImage {
        NSImage(size: NSSize(width: 12, height: 12), flipped: false) { r in
            color(c).setFill()
            NSBezierPath(ovalIn: r.insetBy(dx: 1, dy: 1)).fill()
            return true
        }
    }

    @objc func tabMenuAddToNewGroup(_ sender: NSMenuItem) {
        guard let tab = sender.representedObject as? Tab, let id = addToNewGroup(tab) else { return }
        // Chrome opens the name editor at once: so do we (Cancel keeps it unnamed).
        askGroupName(id)
    }

    @objc func tabMenuAddToGroup(_ sender: NSMenuItem) {
        guard let c = sender.representedObject as? TabGroupChoice, let tab = c.tab else { return }
        addTab(tab, toGroup: c.group)
    }

    @objc func tabMenuRemoveFromGroup(_ sender: NSMenuItem) {
        guard let tab = sender.representedObject as? Tab else { return }
        removeFromGroup(tab)
    }

    @objc func groupMenuToggleCollapsed(_ sender: NSMenuItem) {
        guard let c = sender.representedObject as? TabGroupChoice else { return }
        toggleGroupCollapsed(c.group)
    }

    @objc func groupMenuNewTab(_ sender: NSMenuItem) {
        guard let c = sender.representedObject as? TabGroupChoice else { return }
        newTab(inGroup: c.group)
    }

    @objc func groupMenuRename(_ sender: NSMenuItem) {
        guard let c = sender.representedObject as? TabGroupChoice else { return }
        askGroupName(c.group)
    }

    @objc func groupMenuColor(_ sender: NSMenuItem) {
        guard let c = sender.representedObject as? TabGroupChoice, let color = c.color else { return }
        setGroupColor(c.group, color)
    }

    @objc func groupMenuMoveToNewWindow(_ sender: NSMenuItem) {
        guard let c = sender.representedObject as? TabGroupChoice else { return }
        moveGroupToNewWindow(c.group)
    }

    @objc func groupMenuUngroup(_ sender: NSMenuItem) {
        guard let c = sender.representedObject as? TabGroupChoice else { return }
        ungroup(c.group)
    }

    @objc func groupMenuClose(_ sender: NSMenuItem) {
        guard let c = sender.representedObject as? TabGroupChoice else { return }
        closeGroup(c.group)
    }

    /// A sheet with the group's name (Return saves, Escape cancels).
    func askGroupName(_ id: UUID) {
        guard let window, window.attachedSheet == nil, let info = tabGroups[id] else { return }
        let alert = NSAlert()
        alert.messageText = "Name This Group"
        alert.informativeText = "Leave it empty to show the group by its color."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(string: info.name)
        field.placeholderString = "Group name"
        field.frame = NSRect(x: 0, y: 0, width: 240, height: 24)
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        askingGroupNameForTest = alert
        alert.beginSheetModal(for: window) { [weak self] r in
            self?.askingGroupNameForTest = nil
            if r == .alertFirstButtonReturn { self?.renameGroup(id, to: field.stringValue) }
        }
    }
}

/// A group (and, for Add Tab to Group, the tab; for a color item, the
/// color) behind a menu item. The tab is weak: the menu may outlive it.
final class TabGroupChoice: NSObject {
    weak var tab: Tab?
    let group: UUID
    let color: TabGroupColor?
    init(tab: Tab?, group: UUID, color: TabGroupColor? = nil) {
        self.tab = tab; self.group = group; self.color = color
    }
}

/// The chip before a group's tabs: its name on its color (a dot of its
/// color when it has no name, or in a collapsed column); collapsed, its
/// name and tab count ("Work · 3", just the count without a name or in a
/// collapsed column). Click: collapse or expand; right-click or
/// Control-click: the group's menu. Not a button, so the strip's tab
/// buttons (and the drag math over them) are just tabs.
final class TabGroupChip: NSView {
    let id: UUID
    weak var controller: BrowserWindowController?
    private let label = NSTextField(labelWithString: "")
    private let dotOnly: Bool

    let collapsed: Bool

    init(id: UUID, info: SessionSnapshot.GroupEntry, count: Int, compact: Bool, controller: BrowserWindowController) {
        self.id = id
        self.controller = controller
        collapsed = info.collapsed
        let text = !info.collapsed ? info.name : compact ? "\(count)" : TabGroups.collapsedLabel(name: info.name, count: count)
        dotOnly = text.isEmpty || (compact && !info.collapsed)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        let color = BrowserWindowController.color(info.color)
        layer?.backgroundColor = color.cgColor
        layer?.cornerRadius = dotOnly ? 6 : 5
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        if dotOnly {
            NSLayoutConstraint.activate([widthAnchor.constraint(equalToConstant: 12), heightAnchor.constraint(equalToConstant: 12)])
        } else {
            label.stringValue = text
            label.font = .systemFont(ofSize: 11, weight: .semibold)
            // Dark text on the light colors, white on the rest.
            label.textColor = info.color == .yellow || info.color == .cyan ? .black : .white
            label.lineBreakMode = .byTruncatingTail
            label.translatesAutoresizingMaskIntoConstraints = false
            label.setAccessibilityElement(false)
            addSubview(label)
            let most = widthAnchor.constraint(lessThanOrEqualToConstant: 140)
            NSLayoutConstraint.activate([
                most, heightAnchor.constraint(equalToConstant: 18),
                label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 7),
                label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -7),
                label.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        setContentHuggingPriority(.required, for: .horizontal)
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    var name: String { label.stringValue }
    var isDot: Bool { dotOnly }

    /// As wide as its name (the strip shares its width by intrinsic sizes).
    override var intrinsicContentSize: NSSize {
        dotOnly ? NSSize(width: 12, height: 12) : NSSize(width: min(140, ceil(label.intrinsicContentSize.width) + 14), height: 18)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { return showMenu() }
        // A double click is one toggle, not two.
        guard event.clickCount == 1 else { return }
        controller?.toggleGroupCollapsed(id) // re-renders the strip: this chip leaves it
    }
    /// Full Keyboard Access (Tab moves through all controls): the chip takes
    /// focus as the tab buttons around it do; Space or Return collapses or
    /// expands it, ⌃Return or ⇧F10 opens its menu (Chrome's keys for a
    /// group header). `focusableForTest`: e2e runs with the setting off.
    static var focusableForTest = false
    override var acceptsFirstResponder: Bool { NSApp.isFullKeyboardAccessEnabled || Self.focusableForTest }
    override var canBecomeKeyView: Bool { acceptsFirstResponder && !isHiddenOrHasHiddenAncestor }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() {
        let r = dotOnly ? 6.0 : 5.0
        NSBezierPath(roundedRect: bounds, xRadius: r, yRadius: r).fill()
    }

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        // From the keyboard, a chip scrolled out of the strip comes into view.
        if ok, NSApp.currentEvent?.type != .leftMouseDown { _ = controller?.revealFocusedTabButton(self) }
        return ok
    }

    override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let isReturn = event.keyCode == 36 || event.keyCode == 76 // Return, Enter
        let menu = (isReturn && mods == [.control]) || (event.keyCode == 109 && mods == [.shift]) // ⌃Return, ⇧F10
        let press = (isReturn || event.keyCode == 49) && mods.isEmpty // Return, Enter, Space
        guard menu || press else { return super.keyDown(with: event) }
        // Held down: once (as a button), not on and off.
        guard !event.isARepeat else { return }
        if menu { showMenu() } else { controller?.toggleGroupCollapsed(id) }
    }

    override func menu(for event: NSEvent) -> NSMenu? { controller?.groupMenu(for: id) }
    override func accessibilityPerformPress() -> Bool { controller?.toggleGroupCollapsed(id); return true }
    override func accessibilityPerformShowMenu() -> Bool { showMenu(); return true }
    override func isAccessibilityExpanded() -> Bool { !collapsed }

    func showMenu() {
        guard let menu = controller?.groupMenu(for: id) else { return }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: isFlipped ? bounds.maxY + 4 : -4), in: self)
    }
}
