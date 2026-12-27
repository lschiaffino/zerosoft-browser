import AppKit
import BrowserCore

/// Shown over a tab whose page crashed and was not reloaded by itself
/// (it crashed twice in a row, or it was a form result). Native, so the
/// page can't draw or fake it.
final class CrashPanel: NSView {
    let titleLabel = NSTextField(labelWithString: "")
    let detailLabel = NSTextField(wrappingLabelWithString: "")
    let reloadButton = NSButton(title: "Reload", target: nil, action: nil)

    override init(frame: NSRect) {
        super.init(frame: frame)
        let icon = NSImageView(image: NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: "Page crashed")!)
        icon.symbolConfiguration = .init(pointSize: 40, weight: .regular)
        icon.contentTintColor = .secondaryLabelColor
        titleLabel.font = .systemFont(ofSize: 20, weight: .semibold)
        titleLabel.alignment = .center
        detailLabel.font = .systemFont(ofSize: 13)
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.alignment = .center
        reloadButton.bezelStyle = .rounded
        reloadButton.controlSize = .large
        let stack = NSStackView(views: [icon, titleLabel, detailLabel, reloadButton])
        stack.orientation = .vertical
        stack.spacing = 12
        stack.setCustomSpacing(20, after: detailLabel)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -40),
            detailLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 440),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 24),
        ])
        setAccessibilityRole(.group)
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(_ reason: CrashRecovery.Reason, host: String) {
        titleLabel.stringValue = CrashRecovery.title(reason)
        detailLabel.stringValue = CrashRecovery.detail(reason, host: host)
        setAccessibilityLabel(titleLabel.stringValue)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
    }

    // Clicks never fall through to the dead page under it.
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) ?? (frame.contains(point) ? self : nil) }
}
