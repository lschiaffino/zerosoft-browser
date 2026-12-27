import AppKit
import BrowserCore
import WebKit

/// Find in page (⌘F, ⌘G, ⇧⌘G). The search runs in its own isolated content
/// world (find.js) and the highlights are a native overlay, so the page never
/// learns what you searched for: no keydown for the shortcut (handled before
/// the web view), no selection change, no DOM or CSS change, no focus moved
/// inside the page. Only the scroll that brings an off-screen match into view
/// is visible to it, as in every browser.
final class FindBar: NSView, NSSearchFieldDelegate {
    let field = NSSearchField()
    let countLabel = NSTextField(labelWithString: "")
    private let arrows = NSSegmentedControl()
    private let done = NSButton(title: "Done", target: nil, action: nil)

    var onChange: ((String) -> Void)?
    var onStep: ((Bool) -> Void)?
    var onClose: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        field.placeholderString = "Find on Page"
        field.delegate = self
        field.sendsSearchStringImmediately = true
        field.sendsWholeSearchString = false
        field.recentsAutosaveName = nil // never keep past searches
        field.setAccessibilityLabel("Find on page")
        field.translatesAutoresizingMaskIntoConstraints = false
        field.widthAnchor.constraint(equalToConstant: 260).isActive = true

        countLabel.font = .systemFont(ofSize: 12)
        countLabel.textColor = .secondaryLabelColor
        countLabel.alignment = .right
        countLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        arrows.segmentCount = 2
        arrows.trackingMode = .momentary
        arrows.setImage(NSImage(systemSymbolName: "chevron.left", accessibilityDescription: "Previous match"), forSegment: 0)
        arrows.setImage(NSImage(systemSymbolName: "chevron.right", accessibilityDescription: "Next match"), forSegment: 1)
        arrows.setToolTip("Previous (⇧⌘G)", forSegment: 0)
        arrows.setToolTip("Next (⌘G)", forSegment: 1)
        arrows.target = self; arrows.action = #selector(arrowClicked(_:))

        done.bezelStyle = .rounded
        done.controlSize = .small
        done.target = self; done.action = #selector(doneClicked(_:))

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let row = NSStackView(views: [spacer, countLabel, field, arrows, done])
        row.orientation = .horizontal
        row.spacing = 8
        row.edgeInsets = NSEdgeInsets(top: 0, left: 10, bottom: 0, right: 10)
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        let line = NSBox(); line.boxType = .separator
        line.translatesAutoresizingMaskIntoConstraints = false
        addSubview(line)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -1),
            line.leadingAnchor.constraint(equalTo: leadingAnchor),
            line.trailingAnchor.constraint(equalTo: trailingAnchor),
            line.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        setAccessibilityRole(.group)
        setAccessibilityLabel("Find on page")
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(_ session: FindSession) {
        countLabel.stringValue = session.label
        countLabel.textColor = session.label == "No results" ? .systemRed : .secondaryLabelColor
        arrows.isEnabled = session.count > 0
    }

    @objc private func arrowClicked(_ sender: NSSegmentedControl) { onStep?(sender.selectedSegment == 1) }
    @objc private func doneClicked(_ sender: Any?) { onClose?() }

    func controlTextDidChange(_ obj: Notification) { onChange?(field.stringValue) }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            // Return: next, ⇧Return: previous (Safari, Chrome).
            onStep?(!(NSApp.currentEvent?.modifierFlags.contains(.shift) ?? false)); return true
        case #selector(NSResponder.cancelOperation(_:)):
            onClose?(); return true
        default:
            return false
        }
    }
}

/// Native highlights over the web view: never part of the page.
final class FindOverlay: NSView {
    var current: [NSRect] = [] { didSet { needsDisplay = true } }
    var others: [NSRect] = [] { didSet { needsDisplay = true } }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil } // clicks go to the page
    override func isAccessibilityElement() -> Bool { false }

    override func draw(_ dirtyRect: NSRect) { paint { $0 } }

    /// Test aid (screenshots): paints the highlights into the current
    /// context at `frame` (unflipped coordinates of the capture).
    func paintForCapture(at frame: NSRect) {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            paint { NSRect(x: frame.minX + $0.minX, y: frame.maxY - $0.maxY, width: $0.width, height: $0.height) }
        }
    }

    private func paint(_ map: (NSRect) -> NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        NSColor.systemYellow.withAlphaComponent(dark ? 0.35 : 0.4).setFill()
        for r in others.map(map) { NSBezierPath(roundedRect: r.insetBy(dx: -1, dy: -1), xRadius: 3, yRadius: 3).fill() }
        for r in current.map(map) {
            let p = NSBezierPath(roundedRect: r.insetBy(dx: -2, dy: -1), xRadius: 3, yRadius: 3)
            NSColor.findHighlightColor.withAlphaComponent(0.55).setFill()
            p.fill()
            NSColor.systemOrange.setStroke()
            p.lineWidth = 1.5
            p.stroke()
        }
    }
}

/// Receives rectangles from find.js. Registered only in the find world, so
/// page scripts can't post to it; the values are still parsed defensively.
final class FindMessageHandler: NSObject, WKScriptMessageHandler {
    weak var tab: Tab?
    init(tab: Tab) { self.tab = tab }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let tab, let wv = message.webView, wv === tab.liveWebView,
              let body = message.body as? [String: Any] else { return }
        let width = (body["viewportWidth"] as? NSNumber)?.doubleValue ?? 0
        let generation = (body["generation"] as? NSNumber)?.intValue ?? -1
        tab.onFindRects?(FindGeometry.parse(body["current"], limit: 64), FindGeometry.parse(body["others"]), width, generation)
    }
}

extension Tab {
    static let findWorld = WKContentWorld.world(name: "zerosoft-find")

    static let findJS: String = {
        guard let url = Bundle.module.url(forResource: "find", withExtension: "js"),
              let js = try? String(contentsOf: url, encoding: .utf8) else { return "" }
        return js
    }()

    /// Runs `call` (e.g. `return zsFind.search(q)`) in the find world after
    /// making sure find.js is installed there. Arguments are passed as
    /// values, never spliced into source.
    func findCall(_ call: String, _ args: [String: Any] = [:], completion: @escaping (Any?) -> Void) {
        guard let wv = liveWebView, !Self.findJS.isEmpty else { completion(nil); return }
        wv.callAsyncJavaScript(Self.findJS + "\n" + call, arguments: args, in: nil, in: Self.findWorld) { result in
            completion(try? result.get())
        }
    }
}
