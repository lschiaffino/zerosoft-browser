import AppKit

/// Downloads list shown in a popover from the toolbar (⌥⌘L): name, progress
/// or status, Cancel / Show in Finder. Nothing here opens a file.
final class DownloadsViewController: NSViewController {
    private let stack = NSStackView()
    private var observer: NSObjectProtocol?
    /// The window's store: the list shows only that window's downloads.
    /// Weak: AppKit can keep a closed popover's controller a while, and a
    /// private window's answers must go with the window.
    private weak var store: SiteExceptionStore?

    init(store: SiteExceptionStore) {
        self.store = store
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 360, height: 80))
        // A private window lists only its own downloads, gone when it closes.
        let title = NSTextField(labelWithString: store?.isPrivate == true ? "Downloads in This Private Window" : "Downloads")
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        let clear = NSButton(title: "Clear", target: self, action: #selector(clear(_:)))
        clear.bezelStyle = .inline
        clear.controlSize = .small
        let header = NSStackView(views: [title, NSView(), clear])
        header.orientation = .horizontal
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        let outer = NSStackView(views: [header, stack])
        outer.orientation = .vertical
        outer.alignment = .leading
        outer.spacing = 8
        outer.edgeInsets = NSEdgeInsets(top: 10, left: 12, bottom: 12, right: 12)
        outer.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(outer)
        NSLayoutConstraint.activate([
            outer.topAnchor.constraint(equalTo: root.topAnchor),
            outer.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            outer.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            outer.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            outer.widthAnchor.constraint(equalToConstant: 360),
            header.widthAnchor.constraint(equalTo: outer.widthAnchor, constant: -24),
            stack.widthAnchor.constraint(equalTo: outer.widthAnchor, constant: -24),
        ])
        view = root
        rebuild()
        observer = NotificationCenter.default.addObserver(forName: DownloadManager.didChange, object: nil, queue: .main) { [weak self] _ in
            self?.rebuild()
        }
    }

    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

    @objc private func clear(_ sender: Any?) { if let store { DownloadManager.shared.clearFinished(for: store) } }

    private func rebuild() {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let items = store.map { DownloadManager.shared.items(for: $0).prefix(12) } ?? []
        if items.isEmpty {
            let none = NSTextField(labelWithString: "No downloads")
            none.textColor = .secondaryLabelColor
            stack.addArrangedSubview(none)
        }
        for item in items {
            let row = DownloadRow(item: item)
            stack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        view.layoutSubtreeIfNeeded()
        preferredContentSize = view.fittingSize
    }
}

private final class DownloadRow: NSStackView {
    private let item: DownloadItem

    init(item: DownloadItem) {
        self.item = item
        super.init(frame: .zero)
        orientation = .horizontal
        spacing = 8
        alignment = .centerY

        let icon = NSImageView()
        let ext = (item.name as NSString).pathExtension
        icon.image = item.fileURL.map { NSWorkspace.shared.icon(forFile: $0.path) }
            ?? NSWorkspace.shared.icon(for: .init(filenameExtension: ext.isEmpty ? "data" : ext) ?? .data)
        icon.widthAnchor.constraint(equalToConstant: 28).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 28).isActive = true

        let name = NSTextField(labelWithString: item.name.isEmpty ? (item.sourceURL?.lastPathComponent ?? "Download") : item.name)
        name.font = .systemFont(ofSize: 12, weight: .medium)
        name.lineBreakMode = .byTruncatingMiddle
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let detail: NSView
        switch item.state {
        case .downloading:
            let bar = NSProgressIndicator()
            bar.style = .bar
            bar.isIndeterminate = item.fraction <= 0
            bar.controlSize = .small
            bar.minValue = 0; bar.maxValue = 1
            bar.doubleValue = item.fraction
            if bar.isIndeterminate { bar.startAnimation(nil) }
            detail = bar
        default:
            let l = NSTextField(labelWithString: Self.status(item))
            l.font = .systemFont(ofSize: 11)
            l.textColor = .secondaryLabelColor
            l.lineBreakMode = .byTruncatingTail
            detail = l
        }
        let texts = NSStackView(views: [name, detail])
        texts.orientation = .vertical
        texts.alignment = .leading
        texts.spacing = 2
        detail.widthAnchor.constraint(equalTo: texts.widthAnchor).isActive = true

        let button: NSButton
        switch item.state {
        case .downloading, .waiting:
            button = NSButton(image: NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Cancel")!, target: self, action: #selector(cancel))
            button.toolTip = "Cancel"
        default:
            button = NSButton(image: NSImage(systemSymbolName: "magnifyingglass.circle.fill", accessibilityDescription: "Show in Finder")!, target: self, action: #selector(reveal))
            button.toolTip = "Show in Finder"
            button.isEnabled = item.state == .done
        }
        button.isBordered = false
        button.contentTintColor = .secondaryLabelColor
        button.setContentHuggingPriority(.required, for: .horizontal)
        addArrangedSubview(icon)
        addArrangedSubview(texts)
        addArrangedSubview(button)
        setAccessibilityElement(true)
        setAccessibilityLabel("\(name.stringValue), \(Self.status(item))")
    }

    required init?(coder: NSCoder) { fatalError() }

    static func status(_ item: DownloadItem) -> String {
        switch item.state {
        case .waiting: return "Waiting for your OK"
        case .downloading: return "Downloading"
        case .done: return ByteCountFormatter.string(fromByteCount: item.bytes, countStyle: .file) + " — not opened"
        case .failed(let why): return "Failed: \(why)"
        case .cancelled: return "Cancelled"
        }
    }

    @objc private func cancel() { DownloadManager.shared.cancel(item) }
    @objc private func reveal() { DownloadManager.shared.showInFinder(item) }
}
