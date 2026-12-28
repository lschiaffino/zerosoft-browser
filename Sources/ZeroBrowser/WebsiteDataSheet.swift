import AppKit
import BrowserCore
import WebKit

/// Settings ▸ Privacy ▸ Manage Website Data…: the sites that keep cookies
/// or data in the normal windows' store, with search, Remove (the selected
/// sites) and Remove All (asks first; Return and Escape cancel). A sheet on
/// the Settings window, like Safari's. Private windows' data is theirs and
/// goes when they close, so it is never listed here.
final class WebsiteDataSheet: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    private(set) var table: NSTableView!
    private(set) var search: NSSearchField!
    private(set) var removeButton: NSButton!
    private(set) var removeAllButton: NSButton!
    private(set) var doneButton: NSButton!
    private(set) var status: NSTextField!
    /// What the table shows (filtered by the search).
    private(set) var rows: [SiteData.Row] = []
    /// The "remove all?" question while it is up (tests).
    private(set) var removeAllAlert: NSAlert?
    private var records: [WKWebsiteDataRecord] = []
    /// Sites listed without the search.
    private var total = 0
    private let store: WKWebsiteDataStore
    /// Called after each reload of the list (tests).
    var onReload: (() -> Void)?

    init(store: WKWebsiteDataStore) {
        self.store = store
        let panel = WebsiteDataPanel(contentRect: NSRect(x: 0, y: 0, width: 520, height: 400), styleMask: [.titled, .resizable], backing: .buffered, defer: true)
        panel.minSize = NSSize(width: 440, height: 300)
        super.init(window: panel)
        build(in: panel)
        reload()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func build(in panel: NSPanel) {
        let title = NSTextField(labelWithString: "These websites keep cookies or data on this Mac. Removing a website's data signs you out of it.")
        title.lineBreakMode = .byWordWrapping
        title.maximumNumberOfLines = 2
        title.preferredMaxLayoutWidth = 472
        search = NSSearchField()
        search.placeholderString = "Search"
        search.delegate = self
        search.identifier = NSUserInterfaceItemIdentifier("websiteDataSearch")
        search.setAccessibilityLabel("Search websites")
        table = NSTableView()
        table.allowsMultipleSelection = true
        table.usesAlternatingRowBackgroundColors = true
        table.style = .inset
        table.identifier = NSUserInterfaceItemIdentifier("websiteDataTable")
        table.setAccessibilityLabel("Websites with stored data")
        for (id, name, width) in [("site", "Website", 200.0), ("data", "Data", 260.0)] {
            let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            col.title = name
            col.width = width
            table.addTableColumn(col)
        }
        table.dataSource = self
        table.delegate = self
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        status = NSTextField(labelWithString: "")
        status.textColor = .secondaryLabelColor
        status.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        removeButton = NSButton(title: "Remove", target: self, action: #selector(removeSelected(_:)))
        removeAllButton = NSButton(title: "Remove All…", target: self, action: #selector(removeAll(_:)))
        doneButton = NSButton(title: "Done", target: self, action: #selector(done(_:)))
        doneButton.keyEquivalent = "\r"
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let buttons = NSStackView(views: [removeButton, removeAllButton, spacer, doneButton])
        let stack = NSStackView(views: [title, search, scroll, status, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor), stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor), stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            search.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -40),
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -40),
            buttons.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -40),
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 180),
        ])
        panel.contentView = content
        panel.initialFirstResponder = search
        updateButtons()
    }

    // MARK: Data

    /// Fetches the store's records and shows the ones matching the search.
    func reload() {
        store.fetchDataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes()) { [weak self] all in
            guard let self else { return }
            self.records = all
            self.applySearch()
            self.onReload?()
        }
    }

    func applySearch() {
        let selected = Set(table.selectedRowIndexes.compactMap { $0 < rows.count ? rows[$0].name : nil })
        rows = SiteData.rows(records.map { (name: $0.displayName, types: $0.dataTypes) }, matching: search.stringValue)
        table.reloadData()
        table.selectRowIndexes(IndexSet(rows.indices.filter { selected.contains(rows[$0].name) }), byExtendingSelection: false)
        total = SiteData.rows(records.map { (name: $0.displayName, types: $0.dataTypes) }).count
        status.stringValue = total == 0 ? "No websites keep data on this Mac."
            : search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? (total == 1 ? "1 website" : "\(total) websites")
            : "\(rows.count) of \(total) websites"
        updateButtons()
        NSAccessibility.post(element: status as Any, notification: .valueChanged)
    }

    private func updateButtons() {
        removeButton?.isEnabled = !table.selectedRowIndexes.isEmpty
        removeAllButton?.isEnabled = total > 0
    }

    func controlTextDidChange(_ obj: Notification) { applySearch() }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row < rows.count, let id = tableColumn?.identifier else { return nil }
        let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
            let c = NSTableCellView()
            c.identifier = id
            let f = NSTextField(labelWithString: "")
            f.lineBreakMode = .byTruncatingHead
            f.translatesAutoresizingMaskIntoConstraints = false
            c.addSubview(f)
            c.textField = f
            NSLayoutConstraint.activate([
                f.leadingAnchor.constraint(equalTo: c.leadingAnchor, constant: 2), f.trailingAnchor.constraint(equalTo: c.trailingAnchor, constant: -2),
                f.centerYAnchor.constraint(equalTo: c.centerYAnchor),
            ])
            return c
        }()
        let r = rows[row]
        cell.textField?.stringValue = id.rawValue == "site" ? r.name : r.detail
        cell.textField?.textColor = id.rawValue == "site" ? .labelColor : .secondaryLabelColor
        cell.textField?.toolTip = id.rawValue == "site" ? r.name : nil
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) { updateButtons() }

    // MARK: Actions

    /// Removes the selected sites' data right away (selecting them and
    /// pressing Remove is the intent; Safari does the same).
    @objc func removeSelected(_ sender: Any?) {
        let names = table.selectedRowIndexes.compactMap { $0 < rows.count ? rows[$0].name : nil }
        guard !names.isEmpty else { return }
        guard SiteDataManager.mayClear(store) else { print("site data: refusing to clear a persistent store in a test"); return }
        // Fresh records: a record only covers the data it had when fetched,
        // and the site may have stored more since the list loaded.
        store.fetchDataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes()) { [weak self] fresh in
            guard let self else { return }
            let wanted = Set(SiteData.recordNames(forRows: names, among: fresh.map(\.displayName)))
            let doomed = fresh.filter { wanted.contains($0.displayName) }
            guard !doomed.isEmpty else { self.reload(); return }
            self.store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), for: doomed) { [weak self] in
                self?.table.deselectAll(nil)
                self?.reload()
            }
        }
    }

    @objc func removeAll(_ sender: Any?) {
        guard let window, total > 0 else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Remove data stored by all websites?"
        alert.informativeText = "You'll be signed out of every website in this browser's normal windows, and what they stored (cookies, saved data, cached files) is deleted. Private windows keep theirs until they close."
        let remove = alert.addButton(withTitle: "Remove All")
        remove.hasDestructiveAction = true
        let cancel = alert.addButton(withTitle: "Cancel")
        removeAllAlert = alert
        let escape = SheetKeys.escapeCancels(alert, on: window)
        alert.beginSheetModal(for: window) { [weak self] response in
            SheetKeys.remove(escape)
            guard let self else { return }
            self.removeAllAlert = nil
            guard response == .alertFirstButtonReturn else { return }
            SiteDataManager.clear(since: nil, in: self.store) { [weak self] in self?.reload() }
        }
        remove.keyEquivalent = ""
        cancel.keyEquivalent = "\r"
    }

    @objc func done(_ sender: Any?) {
        guard let window else { return }
        window.sheetParent?.endSheet(window)
        window.orderOut(nil)
    }

    // 4. Return in the search field filters; it doesn't close the list.
    // Escape there clears the search first (then closes, like Done).
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.insertNewline(_:)) { return true }
        if selector == #selector(NSResponder.cancelOperation(_:)), search.stringValue.isEmpty { done(nil); return true }
        return false
    }
}

/// Escape anywhere in the list (not in a non-empty search) closes it, like Done.
final class WebsiteDataPanel: NSPanel {
    override func cancelOperation(_ sender: Any?) {
        (windowController as? WebsiteDataSheet)?.done(sender)
    }
}
