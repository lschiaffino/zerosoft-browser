import AppKit
import BrowserCore

/// The list under the address bar while typing: matching bookmarks, then
/// pages from the local history, then "Search DuckDuckGo for …". Everything comes from this Mac;
/// nothing is sent while typing.
///
/// A borderless child panel that never becomes key, so the address field
/// keeps focus and the page can't draw over it (it is our own window).
final class SuggestionsPopup {
    /// An open tab the typed text matches (TabSearch.switchCandidates).
    struct SwitchTab: Equatable {
        let id: ObjectIdentifier
        let title: String
        let host: String
        let url: URL?
    }

    enum Row: Equatable {
        case tab(SwitchTab)
        case bookmark(Bookmark)
        case page(HistoryEntry)
        case search(String)
    }

    private(set) var rows: [Row] = []
    /// Highlighted row (arrow keys), or nil: Return then uses the typed text.
    private(set) var selected: Int?
    var onPick: ((Row) -> Void)?

    private let panel: SuggestionsPanel
    private let background = NSVisualEffectView()
    private let stack = NSStackView()
    static let rowHeight: CGFloat = 28
    static let maxPages = 7
    static let maxBookmarks = 3

    init() {
        panel = SuggestionsPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.hidesOnDeactivate = true
        panel.isReleasedWhenClosed = false
        background.material = .menu
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 8
        background.layer?.masksToBounds = true
        stack.orientation = .vertical
        stack.spacing = 0
        stack.alignment = .leading
        stack.edgeInsets = NSEdgeInsets(top: 4, left: 4, bottom: 4, right: 4)
        stack.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: background.topAnchor),
            stack.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: background.trailingAnchor),
        ])
        panel.contentView = background
        panel.setAccessibilityRole(.list)
        panel.setAccessibilityLabel("Address bar suggestions")
    }

    var isShown: Bool { panel.isVisible }
    /// Test aid: the list's view and its frame in screen coordinates.
    var viewForCapture: (NSView, NSRect)? { isShown ? (background, panel.frame) : nil }

    /// Rows for `typed` (the user's own text, without inline completion).
    /// `history` nil: history is off (bookmarks still show).
    /// `tabs`: open tabs to offer first as "Switch to Tab"; a history page
    /// that is one of them isn't listed again.
    static func rows(for typed: String, history: History?, bookmarks: Bookmarks, now: Date, tabs: [SwitchTab] = []) -> [Row] {
        let merged = Bookmarks.merge(bookmarks: bookmarks.suggestions(for: typed, limit: maxBookmarks),
                                     pages: history?.suggestions(for: typed, limit: maxPages, now: now) ?? [],
                                     maxBookmarks: maxBookmarks, total: maxPages)
        guard !tabs.isEmpty || !merged.strong.isEmpty || !merged.pages.isEmpty || !merged.weak.isEmpty else { return [] }
        let q = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        // A search row only when Return would search (not for "example.com").
        let isSearch = Omnibox.url(for: q)?.host == "duckduckgo.com" && !q.lowercased().contains("duckduckgo.com")
        let pages = merged.pages.filter { e in !tabs.contains { TabSearch.samePage($0.url, URL(string: e.url)) } }
        return tabs.map { .tab($0) } + merged.strong.map { .bookmark($0) } + pages.map { .page($0) } + merged.weak.map { .bookmark($0) }
            + (isSearch ? [.search(q)] : [])
    }

    func show(_ rows: [Row], below field: NSView) {
        guard !rows.isEmpty, let parent = field.window else { close(); return }
        if rows != self.rows { selected = nil }
        self.rows = rows
        rebuild()
        let fieldRect = parent.convertToScreen(field.convert(field.bounds, to: nil))
        let height = CGFloat(rows.count) * Self.rowHeight + 8
        let frame = NSRect(x: fieldRect.minX, y: fieldRect.minY - height - 4, width: fieldRect.width, height: height)
        panel.setFrame(frame, display: true)
        if panel.parent == nil { parent.addChildWindow(panel, ordered: .above) }
        panel.orderFront(nil)
    }

    func close() {
        rows = []
        selected = nil
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
    }

    /// Arrow keys: moves the highlight, wrapping to "none" past either end.
    func move(_ delta: Int) {
        guard !rows.isEmpty else { return }
        switch (selected, delta > 0) {
        case (nil, true): selected = 0
        case (nil, false): selected = rows.count - 1
        case (let i?, _):
            let j = i + (delta > 0 ? 1 : -1)
            selected = rows.indices.contains(j) ? j : nil
        }
        rebuild()
    }

    var selectedRow: Row? { selected.map { rows[$0] } }

    private func rebuild() {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (i, row) in rows.enumerated() {
            let v = SuggestionRowView(row: row, highlighted: i == selected) { [weak self] in self?.onPick?(row) }
            v.translatesAutoresizingMaskIntoConstraints = false
            stack.addArrangedSubview(v)
            v.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -8).isActive = true
            v.heightAnchor.constraint(equalToConstant: Self.rowHeight).isActive = true
        }
    }
}

private final class SuggestionsPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// One row: icon, title, and the address in secondary text. Clicking it opens it.
private final class SuggestionRowView: NSView {
    private let action: () -> Void
    private let highlighted: Bool
    /// Test aid: the address label.
    private(set) var detailLabel: NSTextField?

    init(row: SuggestionsPopup.Row, highlighted: Bool, action: @escaping () -> Void) {
        self.action = action
        self.highlighted = highlighted
        super.init(frame: .zero)
        let icon: String, title: String, detail: String
        // Bookmark rows: the address keeps its room and the page-chosen name
        // truncates first, so a long title can't push the real site out.
        var hostFirst = false
        switch row {
        case .tab(let t):
            // Open already: Return switches to it instead of loading it again.
            icon = "square.on.square"
            title = t.title
            // Never the title alone: a page without a host says so.
            detail = "Switch to Tab · " + (t.host.isEmpty ? "local page" : t.host)
            hostFirst = true
        case .bookmark(let b):
            // The name is the page's (or the user's); the address next to it is the truth.
            icon = "star"
            title = Bookmarks.menuTitle(b)
            detail = b.host
            hostFirst = true
        case .page(let e):
            icon = "clock"
            title = e.title ?? e.display
            detail = e.display
        case .search(let q):
            icon = "magnifyingglass"
            title = q
            detail = "Search DuckDuckGo"
        }
        let image = NSImageView(image: NSImage(systemSymbolName: icon, accessibilityDescription: nil)!)
        image.contentTintColor = highlighted ? .alternateSelectedControlTextColor : .secondaryLabelColor
        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .systemFont(ofSize: 13)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.textColor = highlighted ? .alternateSelectedControlTextColor : .labelColor
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let detailLabel = NSTextField(labelWithString: "— " + detail)
        detailLabel.font = .systemFont(ofSize: 12)
        detailLabel.lineBreakMode = .byTruncatingTail
        detailLabel.textColor = highlighted ? .alternateSelectedControlTextColor : .secondaryLabelColor
        // Bookmark rows show the bare host (at most 253 characters): it never
        // shrinks, and if it ever must, it is cut from the start so the
        // registrable end ("…evil.example") stays.
        detailLabel.setContentCompressionResistancePriority(hostFirst ? .required : .defaultLow - 1, for: .horizontal)
        if hostFirst { detailLabel.lineBreakMode = .byTruncatingHead }
        self.detailLabel = detailLabel
        let h = NSStackView(views: [image, titleLabel, detailLabel])
        h.orientation = .horizontal
        h.spacing = 6
        h.edgeInsets = NSEdgeInsets(top: 0, left: 8, bottom: 0, right: 8)
        h.translatesAutoresizingMaskIntoConstraints = false
        addSubview(h)
        NSLayoutConstraint.activate([
            h.leadingAnchor.constraint(equalTo: leadingAnchor),
            h.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            h.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(row == .search(title) ? "Search DuckDuckGo for \(title)" : "\(title), \(detail)")
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        guard highlighted else { return }
        NSColor.selectedContentBackgroundColor.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5).fill()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { action() }
    }
}
