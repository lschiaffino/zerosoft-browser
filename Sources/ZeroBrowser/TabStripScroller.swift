import AppKit
import BrowserCore

/// The strip across the top, scrolling sideways once its tabs reach
/// `TabStripScroll.minimumWidth` (Firefox's way; Safari and Chrome shrink
/// them to slivers). No scroller is drawn: the row is 26 pt and a legacy
/// scroller ("Show scroll bars: Always") would cover the titles. A plain
/// wheel scrolls it, as does a sideways swipe.
final class TabStripScrollView: NSScrollView {
    override func scrollWheel(with event: NSEvent) {
        let clip = contentView
        guard let o = TabStripScroll.originAfterScroll(
            origin: Double(clip.bounds.origin.x), deltaX: Double(event.scrollingDeltaX), deltaY: Double(event.scrollingDeltaY),
            precise: event.hasPreciseScrollingDeltas, visibleWidth: Double(clip.bounds.width),
            contentWidth: Double(documentView?.frame.width ?? 0)) else {
            // Nothing to scroll here: as if the strip weren't a scroller.
            nextResponder?.scrollWheel(with: event)
            return
        }
        scrollStrip(to: CGFloat(o))
    }

    /// The strip's content from `x` on is at the visible left edge.
    func scrollStrip(to x: CGFloat) {
        let clip = contentView
        guard x != clip.bounds.origin.x else { return }
        clip.scroll(to: NSPoint(x: x, y: clip.bounds.origin.y))
        reflectScrolledClipView(clip)
    }

    // MARK: Edge fade

    /// Fades the ends of the strip where tabs are scrolled out of view
    /// (`TabStripScroll.fadeStops`), so the row shows there is more to
    /// scroll to without arrows or a scroller. No mask (no offscreen
    /// pass) while everything fits.
    private let fadeMask: CAGradientLayer = {
        let g = CAGradientLayer()
        g.startPoint = CGPoint(x: 0, y: 0.5)
        g.endPoint = CGPoint(x: 1, y: 0.5)
        return g
    }()
    /// The stops now shown (nil: no fade), for tests and the screenshot.
    private(set) var fadeStopsShown: [(location: Double, opacity: Double)]?

    override func reflectScrolledClipView(_ clip: NSClipView) {
        super.reflectScrolledClipView(clip)
        updateFade()
    }

    override func layout() {
        super.layout()
        updateFade()
    }

    func updateFade() {
        let stops = TabStripScroll.fadeStops(origin: Double(stripOrigin), visibleWidth: Double(stripVisibleWidth),
                                             contentWidth: Double(stripContentWidth))
        fadeStopsShown = stops
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard let stops else {
            if layer?.mask != nil { layer?.mask = nil }
            return
        }
        wantsLayer = true
        fadeMask.frame = bounds
        fadeMask.contentsScale = window?.backingScaleFactor ?? 2
        fadeMask.colors = stops.map { NSColor.black.withAlphaComponent(CGFloat($0.opacity)).cgColor }
        fadeMask.locations = stops.map { NSNumber(value: $0.location) }
        if layer?.mask !== fadeMask { layer?.mask = fadeMask }
    }

    /// `cacheDisplay` ignores layer masks: the screenshot paints the fade
    /// over the strip, as the window's background shows through it.
    func paintFadeForCapture(at r: NSRect) {
        guard let stops = fadeStopsShown, r.width > 0 else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let bg = NSColor.windowBackgroundColor
            let colors = stops.map { bg.withAlphaComponent(1 - CGFloat($0.opacity)) }
            var locations = stops.map { CGFloat($0.location) }
            NSGradient(colors: colors, atLocations: &locations, colorSpace: .sRGB)?.draw(in: r, angle: 0)
        }
    }

    var stripOrigin: CGFloat { contentView.bounds.origin.x }
    var stripContentWidth: CGFloat { documentView?.frame.width ?? 0 }
    var stripVisibleWidth: CGFloat { contentView.bounds.width }
}

extension BrowserWindowController {
    /// Above the strip's wish to fill the row (450) and the window's own
    /// size (500): tabs that would be narrower make the strip scroll
    /// instead, never the window wider (the scroller gives way first).
    static let tabMinimumWidthPriority = NSLayoutConstraint.Priority(rawValue: 990)

    /// Built once: the scroller in the top row and its content view. The
    /// content is as wide as the row (the tabs share it, as before) or,
    /// when the tabs at their minimum need more, wider, and it scrolls.
    func buildTabStripScroll() {
        let s = tabStripScroll
        s.drawsBackground = false
        s.borderType = .noBorder
        s.hasHorizontalScroller = false
        s.hasVerticalScroller = false
        s.horizontalScrollElasticity = .none
        s.verticalScrollElasticity = .none
        s.documentView = tabStripDoc
        s.translatesAutoresizingMaskIntoConstraints = false
        tabStripDoc.translatesAutoresizingMaskIntoConstraints = false
        // Takes the row's free width; never asks for any of its own.
        s.setContentHuggingPriority(.defaultLow - 1, for: .horizontal)
        s.setContentCompressionResistancePriority(.defaultLow - 1, for: .horizontal)
        let clip = s.contentView
        let fill = tabStripDoc.widthAnchor.constraint(equalTo: clip.widthAnchor)
        fill.priority = NSLayoutConstraint.Priority(rawValue: 450)
        // The row's height (gives way while the row is hidden for the column).
        let height = s.heightAnchor.constraint(equalToConstant: 26)
        height.priority = .defaultHigh
        // The row's free width (as the strip had before it scrolled): above
        // the row's gravity spacing, below the window's size and New Tab.
        let wide = s.widthAnchor.constraint(equalToConstant: 100_000)
        wide.priority = NSLayoutConstraint.Priority(rawValue: 300)
        NSLayoutConstraint.activate([
            height, wide,
            tabStripDoc.topAnchor.constraint(equalTo: clip.topAnchor),
            tabStripDoc.bottomAnchor.constraint(equalTo: clip.bottomAnchor),
            tabStripDoc.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            tabStripDoc.widthAnchor.constraint(greaterThanOrEqualTo: clip.widthAnchor),
            fill,
        ])
    }

    /// The strip into the scroller's content (from the column, or at launch).
    func placeStripInScroller() {
        tabStrip.translatesAutoresizingMaskIntoConstraints = false
        tabStripDoc.addSubview(tabStrip)
        // Fills the content, and ends early only when every tab is at its widest.
        let fill = tabStrip.trailingAnchor.constraint(equalTo: tabStripDoc.trailingAnchor)
        fill.priority = NSLayoutConstraint.Priority(rawValue: 450)
        NSLayoutConstraint.activate([
            tabStrip.leadingAnchor.constraint(equalTo: tabStripDoc.leadingAnchor),
            tabStrip.trailingAnchor.constraint(lessThanOrEqualTo: tabStripDoc.trailingAnchor),
            fill,
            tabStrip.centerYAnchor.constraint(equalTo: tabStripDoc.centerYAnchor),
        ])
    }

    /// The tab in front, scrolled into view in a strip too long for the row.
    func revealCurrentTabInStrip() {
        guard let b = tabButtons.first(where: { ($0 as? TabButton)?.tab === current }) else { return }
        guard revealInStrip(b) else { return }
        revealedTab = current
        revealedIndex = tabs.firstIndex { $0 === current } ?? -1
    }

    /// Scrolls the strip just enough to show this tab button (with room
    /// beside it). False when the window isn't laid out yet (no width to
    /// scroll in: try again at the next change).
    @discardableResult
    func revealInStrip(_ b: NSView) -> Bool {
        let s = tabStripScroll
        guard b.isDescendant(of: tabStripDoc) else { return false }
        // The new or moved tab's place, measured now (the row, not the page).
        (tabRow ?? s).layoutSubtreeIfNeeded()
        guard s.stripVisibleWidth > 0 else { return false }
        let r = b.convert(b.bounds, to: tabStripDoc)
        let o = TabStripScroll.originToReveal(tabMinX: Double(r.minX), tabMaxX: Double(r.maxX), origin: Double(s.stripOrigin),
                                              visibleWidth: Double(s.stripVisibleWidth), contentWidth: Double(s.stripContentWidth))
        s.scrollStrip(to: CGFloat(o))
        return true
    }

    /// A tab reached without the pointer (Full Keyboard Access's Tab key,
    /// VoiceOver's cursor): scrolled into view, in the strip or the column.
    @discardableResult
    func revealFocusedTabButton(_ b: NSView) -> Bool {
        if tabAxis == .horizontal { return revealInStrip(b) }
        b.scrollToVisible(b.bounds)
        return true
    }

    /// A tab from another window held near either end of this strip.
    func autoscrollTabs(atScreenPoint p: NSPoint) {
        guard let w = window else { return }
        autoscrollTabs(atWindowPoint: w.convertPoint(fromScreen: p))
    }

    /// A tab dragged near either end of a scrolled strip: it scrolls that way.
    func autoscrollStrip(atWindowPoint p: NSPoint) {
        let area = tabAreaInWindow
        guard p.y >= area.minY - 40, p.y <= area.maxY + 40 else { return }
        let s = tabStripScroll
        guard let o = TabStripScroll.autoscrollOrigin(pointerX: Double(p.x), visibleMinX: Double(area.minX), visibleMaxX: Double(area.maxX),
                                                      origin: Double(s.stripOrigin), contentWidth: Double(s.stripContentWidth)) else { return }
        s.scrollStrip(to: CGFloat(o))
    }
}
