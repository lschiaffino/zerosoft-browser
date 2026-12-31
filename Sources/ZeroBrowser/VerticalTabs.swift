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
        if event.clickCount == 2 { VerticalTabsSetting.width = TabColumnWidth.standard; return }
        let startX = event.locationInWindow.x
        let start = Double(controller.tabColumnWidthConstraint?.constant ?? CGFloat(TabColumnWidth.standard))
        var moved = false
        // The page under the pointer would show its own cursor mid-drag.
        NSCursor.resizeLeftRight.push()
        defer { NSCursor.pop() }
        while window.isVisible, window.attachedSheet == nil {
            guard let e = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp], until: Date(timeIntervalSinceNow: 0.1),
                                           inMode: .eventTracking, dequeue: true) else {
                if NSEvent.pressedMouseButtons & 1 == 0 { break }
                continue
            }
            let w = TabColumnWidth.dragged(from: start, dx: Double(e.locationInWindow.x - startX))
            controller.setTabColumnWidth(CGFloat(w))
            moved = moved || w != start
            if e.type == .leftMouseUp { break }
        }
        // Saved once, at the end: every window follows then.
        if moved, let w = controller.tabColumnWidthConstraint?.constant { VerticalTabsSetting.width = Double(w) }
    }

    // VoiceOver: increment / decrement by 20 pt, the new width read out.
    override func accessibilityPerformIncrement() -> Bool { step(20) }
    override func accessibilityPerformDecrement() -> Bool { step(-20) }
    private func step(_ d: Double) -> Bool {
        VerticalTabsSetting.width += d
        NSAccessibility.post(element: self, notification: .valueChanged)
        return true
    }
    override func accessibilityValue() -> Any? { Int(VerticalTabsSetting.width) }
    override func accessibilityMinValue() -> Any? { Int(TabColumnWidth.minimum) }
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

        let newTab = NSButton(title: "New Tab", image: NSImage(systemSymbolName: "plus", accessibilityDescription: nil)!,
                              target: self, action: #selector(newTab(_:)))
        newTab.bezelStyle = .recessed
        newTab.isBordered = false
        newTab.imagePosition = .imageLeading
        newTab.alignment = .left
        newTab.font = .systemFont(ofSize: 12)
        newTab.contentTintColor = .secondaryLabelColor
        newTab.toolTip = "New Tab (⌘T)"
        tabColumnPrivateBadge.setContentHuggingPriority(.required, for: .horizontal)
        let foot = NSStackView(views: [newTab, NSView(), tabColumnPrivateBadge])
        foot.orientation = .horizontal
        foot.edgeInsets = NSEdgeInsets(top: 0, left: 8, bottom: 0, right: 10)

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
            foot.heightAnchor.constraint(equalToConstant: 26),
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

    /// Sets the column's width now (during a drag, before it is saved).
    func setTabColumnWidth(_ w: CGFloat) {
        let w = CGFloat(TabColumnWidth.clamped(Double(w)))
        guard let c = tabColumnWidthConstraint, c.constant != w else { return }
        c.constant = w
        window?.contentView?.layoutSubtreeIfNeeded()
    }

    /// Follows the setting: moves the same tab strip (and its buttons, with
    /// everything they do) between the top row and the column.
    func syncTabLayout() {
        let axis: TabStripAxis = VerticalTabsSetting.isOn ? .vertical : .horizontal
        guard axis != tabAxis || tabStrip.superview == nil else { return }
        tabAxis = axis
        guard let tabRow else { return }
        // Leaves its current place (with the constraints that held it there).
        if tabStrip.superview === tabRow { tabRow.removeArrangedSubview(tabStrip) }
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
            tabRow.insertArrangedSubview(tabStrip, at: 0)
        }
        // The top row goes away; the toolbar moves up beside the window buttons.
        tabRow.isHidden = vertical
        tabRowHeight?.constant = vertical ? 0 : 26
        toolbarTop?.constant = vertical ? -2 : 6
        toolbarStack?.edgeInsets.left = vertical ? 78 : 10
        tabColumn.isHidden = !vertical
        NSLayoutConstraint.deactivate(vertical ? horizontalOnly : verticalOnly)
        NSLayoutConstraint.activate(vertical ? verticalOnly : horizontalOnly)
        renderTabs()
        window?.contentView?.layoutSubtreeIfNeeded()
        if vertical { revealCurrentTabInColumn() }
    }

    /// Keeps the tab in front visible in a long column.
    func revealCurrentTabInColumn() {
        guard let b = tabButtons.first(where: { ($0 as? TabButton)?.tab === current }) else { return }
        revealedTab = current
        tabColumnDoc.layoutSubtreeIfNeeded()
        let r = b.convert(b.bounds, to: tabColumnDoc)
        tabColumnDoc.scrollToVisible(r.insetBy(dx: 0, dy: -4))
    }

    /// While a tab is dragged near the top or bottom edge of a long
    /// column, the list scrolls that way (a step per event or 0.1 s), so a
    /// tab can be taken past the rows in view.
    func autoscrollColumn(atWindowPoint p: NSPoint) {
        guard tabAxis == .vertical else { return }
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
        let v: NSView = tabAxis == .vertical ? tabColumnScroll : tabStrip
        return v.convert(v.bounds, to: nil)
    }

    /// Right-click beside the tabs (Chrome's place for it).
    func tabLayoutMenu() -> NSMenu {
        let m = NSMenu()
        m.addItem(withTitle: "Show Tabs Vertically", action: #selector(toggleVerticalTabs(_:)), keyEquivalent: "").target = self
        m.addItem(withTitle: "New Tab", action: #selector(newTab(_:)), keyEquivalent: "").target = self
        return m
    }

    @objc func toggleVerticalTabs(_ sender: Any?) { VerticalTabsSetting.isOn.toggle() }

    static func verticalTabsMenuTitle() -> String {
        VerticalTabsSetting.isOn ? "Show Tabs at the Top" : "Show Tabs Vertically"
    }
}
