import AppKit
import BrowserCore

/// View ▸ Show Tabs Vertically / Show Tabs at the Top, as in Chrome (also
/// on a right-click beside the tabs). One setting for every window,
/// remembered across launches; test sessions keep it in memory only.
enum VerticalTabsSetting {
    static let didChange = Notification.Name("ZeroVerticalTabsDidChange")
    static let key = "ShowTabsVertically"
    /// False in test sessions: never touch the real defaults.
    static var persists = true
    private static var memory: Bool?

    static var isOn: Bool {
        get { memory ?? (persists ? UserDefaults.standard.bool(forKey: key) : false) }
        set {
            guard newValue != isOn else { return }
            memory = newValue
            if persists { UserDefaults.standard.set(newValue, forKey: key) }
            NotificationCenter.default.post(name: didChange, object: nil)
        }
    }

    /// The column's width, dragged by its edge (`TabColumnWidth`). Every
    /// window follows; posted as `widthDidChange` once a drag ends.
    static let widthDidChange = Notification.Name("ZeroTabColumnWidthDidChange")
    static let widthKey = "TabColumnWidth"
    private static var widthMemory: Double?

    static var width: Double {
        get {
            if let widthMemory { return widthMemory }
            // A number only (a hand-written Boolean would bridge to 1 pt).
            guard persists, let n = UserDefaults.standard.object(forKey: widthKey) as? NSNumber,
                  CFGetTypeID(n) != CFBooleanGetTypeID() else { return TabColumnWidth.standard }
            return TabColumnWidth.clamped(n.doubleValue)
        }
        set {
            let w = TabColumnWidth.clamped(newValue)
            widthMemory = w
            if persists { UserDefaults.standard.set(w, forKey: widthKey) }
            NotificationCenter.default.post(name: widthDidChange, object: nil)
        }
    }

    /// View ▸ Collapse Tab Column (⌃⌘S): the column shrinks to one letter
    /// per tab; `width` is kept to open at again. Posts `widthDidChange`.
    static let collapsedKey = "TabColumnCollapsed"
    private static var collapsedMemory: Bool?

    static var isCollapsed: Bool {
        get { collapsedMemory ?? (persists ? UserDefaults.standard.bool(forKey: collapsedKey) : false) }
        set {
            guard newValue != isCollapsed else { return }
            collapsedMemory = newValue
            if persists { UserDefaults.standard.set(newValue, forKey: collapsedKey) }
            NotificationCenter.default.post(name: widthDidChange, object: nil)
        }
    }

    /// The column's width on screen, collapsed or not.
    static var shownWidth: Double { TabColumnWidth.shown(width: width, collapsed: isCollapsed) }

    /// Both at once (the end of an edge drag, a double-click): every window
    /// follows once, not through an in-between state.
    static func setColumn(width w: Double, collapsed c: Bool) {
        let w = TabColumnWidth.clamped(w)
        guard w != width || c != isCollapsed else { return }
        widthMemory = w
        collapsedMemory = c
        if persists {
            UserDefaults.standard.set(w, forKey: widthKey)
            UserDefaults.standard.set(c, forKey: collapsedKey)
        }
        NotificationCenter.default.post(name: widthDidChange, object: nil)
    }
}

/// The column's right edge: drag it to make the tabs wider or narrower
/// (the page follows live), double-click it for the standard width.
final class TabColumnResizeHandle: NSView {
    weak var controller: BrowserWindowController?

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.splitter)
        setAccessibilityLabel("Tab column width")
        toolTip = "Drag to resize the tabs. Double-click for the standard width."
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard let controller, let window else { return }
        if event.clickCount == 2 {
            VerticalTabsSetting.setColumn(width: TabColumnWidth.standard, collapsed: false)
            return
        }
        let startX = event.locationInWindow.x
        // The width to open at (kept while collapsed), and whether it starts shut.
        let start = VerticalTabsSetting.width
        let startCollapsed = VerticalTabsSetting.isCollapsed
        var last = (width: start, collapsed: startCollapsed)
        // The page under the pointer would show its own cursor mid-drag.
        NSCursor.resizeLeftRight.push()
        defer { NSCursor.pop() }
        while window.isVisible, window.attachedSheet == nil {
            guard let e = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp], until: Date(timeIntervalSinceNow: 0.1),
                                           inMode: .eventTracking, dequeue: true) else {
                if NSEvent.pressedMouseButtons & 1 == 0 { break }
                continue
            }
            let r = TabColumnWidth.dragged(from: start, startCollapsed: startCollapsed, dx: Double(e.locationInWindow.x - startX))
            // Only this window follows live (its rows change shape on a snap).
            controller.setTabColumnWidth(CGFloat(TabColumnWidth.shown(width: r.width, collapsed: r.collapsed)), collapsed: r.collapsed)
            last = r
            if e.type == .leftMouseUp { break }
        }
        // Saved once, at the end: every window follows then.
        VerticalTabsSetting.setColumn(width: last.width, collapsed: last.collapsed)
    }

    // VoiceOver: increment / decrement by 20 pt, the new width read out.
    override func accessibilityPerformIncrement() -> Bool { step(20) }
    override func accessibilityPerformDecrement() -> Bool { step(-20) }
    private func step(_ d: Double) -> Bool {
        if VerticalTabsSetting.isCollapsed {
            // Collapsed: increment opens it (at the width kept); decrement does nothing.
            guard d > 0 else { return false }
            VerticalTabsSetting.isCollapsed = false
        } else if d < 0, VerticalTabsSetting.width <= TabColumnWidth.minimum {
            VerticalTabsSetting.isCollapsed = true // one step below the minimum: shut
        } else {
            VerticalTabsSetting.width += d
        }
        NSAccessibility.post(element: self, notification: .valueChanged)
        return true
    }
    override func accessibilityValue() -> Any? { Int(VerticalTabsSetting.shownWidth) }
    override func accessibilityMinValue() -> Any? { Int(TabColumnWidth.collapsed) }
    override func accessibilityMaxValue() -> Any? { Int(TabColumnWidth.maximum) }
}

/// Top-down coordinates for the column's scrolling list.
final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

extension BrowserWindowController {
    static let tabColumnWidth = CGFloat(TabColumnWidth.standard)
    static let tabRowHeightInColumn: CGFloat = 26
    /// How hard a strip tab keeps its width: below
    /// `NSLayoutConstraint.Priority.windowSizeStayPut` (500), so many tabs
    /// squeeze instead of widening the window.
    static let tabWidthPriority = NSLayoutConstraint.Priority(rawValue: 400)

    /// The left column: the tab list (scrolls when long), New Tab at its
    /// foot, and the Private badge in a private window. Built once, shown
    /// only while tabs run vertically.
    func buildTabColumn() {
        tabColumn.isHidden = true
        tabColumn.menu = tabLayoutMenu()
        tabColumn.setAccessibilityElement(true)
        tabColumn.setAccessibilityRole(.group)
        tabColumn.setAccessibilityLabel("Tabs")

        tabColumnScroll.drawsBackground = false
        tabColumnScroll.hasVerticalScroller = true
        tabColumnScroll.hasHorizontalScroller = false
        tabColumnScroll.autohidesScrollers = true
        tabColumnScroll.borderType = .noBorder
        tabColumnScroll.documentView = tabColumnDoc
        tabColumnDoc.translatesAutoresizingMaskIntoConstraints = false

        let newTab = tabColumnNewTab
        newTab.title = "New Tab"
        newTab.image = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)
        newTab.target = self
        newTab.action = #selector(newTab(_:))
        newTab.bezelStyle = .recessed
        newTab.isBordered = false
        newTab.imagePosition = .imageLeading
        newTab.alignment = .left
        newTab.font = .systemFont(ofSize: 12)
        newTab.contentTintColor = .secondaryLabelColor
        newTab.toolTip = "New Tab (⌘T)"
        newTab.setAccessibilityLabel("New Tab")
        // A narrow private window's foot: the title gives way, never the fold button.
        newTab.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        newTab.lineBreakMode = .byTruncatingTail
        // Collapse / expand, as the arrow atop Chrome's side tabs.
        let fold = tabColumnCollapseButton
        fold.image = NSImage(systemSymbolName: "sidebar.left", accessibilityDescription: nil)
        fold.imagePosition = .imageOnly
        fold.target = self
        fold.action = #selector(toggleTabColumnCollapsed(_:))
        fold.bezelStyle = .recessed
        fold.isBordered = false
        fold.contentTintColor = .secondaryLabelColor
        fold.setContentHuggingPriority(.required, for: .horizontal)
        fold.setContentCompressionResistancePriority(.required, for: .horizontal)
        fold.toolTip = "Collapse Tabs (⌃⌘S)"
        fold.setAccessibilityLabel("Collapse Tabs")
        tabColumnPrivateBadge.setContentHuggingPriority(.required, for: .horizontal)
        let foot = tabColumnFoot
        foot.setViews([newTab, NSView(), tabColumnPrivateBadge, fold], in: .leading)
        foot.orientation = .horizontal
        foot.spacing = 6
        foot.edgeInsets = NSEdgeInsets(top: 0, left: 8, bottom: 0, right: 10)
        let footHeight = foot.heightAnchor.constraint(equalToConstant: 26)
        tabColumnFootHeight = footHeight

        let edge = NSBox(); edge.boxType = .separator
        tabColumnHandle.controller = self
        for v in [tabColumnScroll, foot, edge, tabColumnHandle] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            tabColumn.addSubview(v)
        }
        let clip = tabColumnScroll.contentView
        NSLayoutConstraint.activate([
            tabColumnScroll.topAnchor.constraint(equalTo: tabColumn.topAnchor),
            tabColumnScroll.leadingAnchor.constraint(equalTo: tabColumn.leadingAnchor),
            tabColumnScroll.trailingAnchor.constraint(equalTo: tabColumnHandle.leadingAnchor),
            tabColumnScroll.bottomAnchor.constraint(equalTo: foot.topAnchor, constant: -4),
            foot.leadingAnchor.constraint(equalTo: tabColumn.leadingAnchor),
            foot.trailingAnchor.constraint(equalTo: edge.leadingAnchor),
            foot.bottomAnchor.constraint(equalTo: tabColumn.bottomAnchor, constant: -6),
            footHeight,
            edge.topAnchor.constraint(equalTo: tabColumn.topAnchor),
            edge.bottomAnchor.constraint(equalTo: tabColumn.bottomAnchor),
            edge.trailingAnchor.constraint(equalTo: tabColumn.trailingAnchor),
            edge.widthAnchor.constraint(equalToConstant: 1),
            tabColumnDoc.topAnchor.constraint(equalTo: clip.topAnchor),
            tabColumnDoc.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            tabColumnDoc.widthAnchor.constraint(equalTo: clip.widthAnchor),
        ])
        // The edge to drag: the last 5 pt of the column, separator included,
        // right of the list's scroller (which never sits under it).
        NSLayoutConstraint.activate([
            tabColumnHandle.topAnchor.constraint(equalTo: tabColumn.topAnchor),
            tabColumnHandle.bottomAnchor.constraint(equalTo: tabColumn.bottomAnchor),
            tabColumnHandle.trailingAnchor.constraint(equalTo: tabColumn.trailingAnchor),
            tabColumnHandle.widthAnchor.constraint(equalToConstant: 5),
        ])
    }

    /// Sets the column's width now (during a drag, before it is saved), and
    /// whether it is collapsed to letters.
    func setTabColumnWidth(_ w: CGFloat, collapsed: Bool, render: Bool = true) {
        let w = collapsed ? CGFloat(TabColumnWidth.collapsed) : CGFloat(TabColumnWidth.clamped(Double(w)))
        let reshape = collapsed != tabColumnCompact
        if reshape { applyTabColumnCompact(collapsed, render: render) }
        guard let c = tabColumnWidthConstraint, c.constant != w || reshape else { return }
        c.constant = w
        window?.contentView?.layoutSubtreeIfNeeded()
    }

    /// Letters or titles: the rows and the foot change shape (a vertical
    /// foot of icons when collapsed).
    func applyTabColumnCompact(_ compact: Bool, render: Bool = true) {
        tabColumnCompact = compact
        let foot = tabColumnFoot
        foot.orientation = compact ? .vertical : .horizontal
        foot.alignment = compact ? .centerX : .centerY
        foot.edgeInsets = compact ? NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
                                  : NSEdgeInsets(top: 0, left: 8, bottom: 0, right: 10)
        foot.arrangedSubviews.first { !($0 is NSButton) && $0 !== tabColumnPrivateBadge }?.isHidden = compact
        tabColumnNewTab.imagePosition = compact ? .imageOnly : .imageLeading
        // New Tab and the fold button, and the eye in a private window.
        let rows = CGFloat(2 + (tabColumnPrivateBadge.isHidden ? 0 : 1))
        tabColumnFootHeight?.constant = compact ? rows * 22 + (rows - 1) * foot.spacing : 26
        if let full = tabColumnBadgeFull {
            // Collapsed: the badge's eye alone (its tooltip and VoiceOver label still say Private).
            tabColumnPrivateBadge.attributedStringValue = compact ? full.attributedSubstring(from: NSRange(location: 0, length: 1)) : full
        }
        let title = compact ? "Expand Tabs" : "Collapse Tabs"
        tabColumnCollapseButton.toolTip = "\(title) (⌃⌘S)"
        tabColumnCollapseButton.setAccessibilityLabel(title)
        if render, tabAxis == .vertical { renderTabs() }
    }

    @objc func toggleTabColumnCollapsed(_ sender: Any?) {
        guard VerticalTabsSetting.isOn else { return }
        VerticalTabsSetting.isCollapsed.toggle()
    }

    static func collapseTabColumnMenuTitle() -> String {
        VerticalTabsSetting.isCollapsed ? "Expand Tab Column" : "Collapse Tab Column"
    }

    /// Follows the setting: moves the same tab strip (and its buttons, with
    /// everything they do) between the top row and the column.
    func syncTabLayout() {
        let axis: TabStripAxis = VerticalTabsSetting.isOn ? .vertical : .horizontal
        guard axis != tabAxis || tabStrip.superview == nil else { return }
        tabAxis = axis
        guard let tabRow else { return }
        // Leaves its current place (with the constraints that held it there).
        tabStrip.removeFromSuperview()
        let vertical = axis == .vertical
        if vertical {
            tabStrip.orientation = .vertical
            tabStrip.alignment = .leading
            tabStrip.distribution = .fill
            tabStrip.spacing = 2
            tabStrip.translatesAutoresizingMaskIntoConstraints = false
            tabColumnDoc.addSubview(tabStrip)
            NSLayoutConstraint.activate([
                tabStrip.topAnchor.constraint(equalTo: tabColumnDoc.topAnchor, constant: 6),
                tabStrip.leadingAnchor.constraint(equalTo: tabColumnDoc.leadingAnchor, constant: 8),
                tabStrip.trailingAnchor.constraint(equalTo: tabColumnDoc.trailingAnchor, constant: -8),
                tabColumnDoc.bottomAnchor.constraint(equalTo: tabStrip.bottomAnchor, constant: 6),
            ])
        } else {
            tabStrip.orientation = .horizontal
            tabStrip.alignment = .centerY
            tabStrip.distribution = .fillProportionally
            tabStrip.spacing = 4
            placeStripInScroller()
        }
        // The top row goes away; the toolbar moves up beside the window buttons.
        tabRow.isHidden = vertical
        tabRowHeight?.constant = vertical ? 0 : 26
        toolbarTop?.constant = vertical ? -2 : 6
        toolbarStack?.edgeInsets.left = vertical ? 78 : 10
        tabColumn.isHidden = !vertical
        NSLayoutConstraint.deactivate(vertical ? horizontalOnly : verticalOnly)
        NSLayoutConstraint.activate(vertical ? verticalOnly : horizontalOnly)
        // Collapsed or changed while the tabs were at the top: the column
        // follows now (the rows are drawn once, just below).
        if vertical { setTabColumnWidth(CGFloat(VerticalTabsSetting.shownWidth), collapsed: VerticalTabsSetting.isCollapsed, render: false) }
        renderTabs()
        window?.contentView?.layoutSubtreeIfNeeded()
        revealCurrentTab()
    }

    /// A window made narrower keeps the tab in front in a scrolling strip's view.
    func keepCurrentTabInViewAfterResize() {
        // Measured after the new size's layout; nothing moves if it's in view.
        if tabAxis == .horizontal { revealCurrentTabInStrip() }
    }

    /// Keeps the tab in front visible in a long column, or in a strip that
    /// scrolls.
    func revealCurrentTab() {
        guard tabAxis == .vertical else { return revealCurrentTabInStrip() }
        guard let b = tabButtons.first(where: { ($0 as? TabButton)?.tab === current }) else { return }
        revealedTab = current
        tabColumnDoc.layoutSubtreeIfNeeded()
        let r = b.convert(b.bounds, to: tabColumnDoc)
        tabColumnDoc.scrollToVisible(r.insetBy(dx: 0, dy: -4))
    }

    /// While a tab is dragged near the top or bottom edge of a long
    /// column (or either end of a scrolling strip), the list scrolls that
    /// way (a step per event or 0.1 s), so a tab can be taken past the
    /// rows in view.
    func autoscrollTabs(atWindowPoint p: NSPoint) {
        guard tabAxis == .vertical else { return autoscrollStrip(atWindowPoint: p) }
        let clip = tabColumnScroll.contentView
        let area = tabAreaInWindow
        guard p.x >= area.minX - 40, p.x <= area.maxX + 40 else { return }
        let edge: CGFloat = 24, step: CGFloat = 14
        var origin = clip.bounds.origin
        let maxY = max(0, tabColumnDoc.frame.height - clip.bounds.height)
        if p.y > area.maxY - edge { origin.y = max(0, origin.y - step) }        // near the top: scroll up
        else if p.y < area.minY + edge { origin.y = min(maxY, origin.y + step) } // near the bottom: scroll down
        else { return }
        guard origin.y != clip.bounds.origin.y else { return }
        clip.scroll(to: origin)
        tabColumnScroll.reflectScrolledClipView(clip)
    }

    /// What a dragged tab is measured against, in window coordinates: the
    /// strip across the top, or the column's visible list.
    var tabAreaInWindow: NSRect {
        // The part in view: a scrolled strip's hidden tabs aren't a place to drop on.
        let v: NSView = tabAxis == .vertical ? tabColumnScroll : tabStripScroll
        return v.convert(v.bounds, to: nil)
    }

    /// Right-click beside the tabs (Chrome's place for it).
    func tabLayoutMenu() -> NSMenu {
        let m = NSMenu()
        m.addItem(withTitle: "Show Tabs Vertically", action: #selector(toggleVerticalTabs(_:)), keyEquivalent: "").target = self
        m.addItem(withTitle: "Collapse Tab Column", action: #selector(toggleTabColumnCollapsed(_:)), keyEquivalent: "").target = self
        m.addItem(withTitle: "New Tab", action: #selector(newTab(_:)), keyEquivalent: "").target = self
        return m
    }

    @objc func toggleVerticalTabs(_ sender: Any?) { VerticalTabsSetting.isOn.toggle() }

    static func verticalTabsMenuTitle() -> String {
        VerticalTabsSetting.isOn ? "Show Tabs at the Top" : "Show Tabs Vertically"
    }
}
