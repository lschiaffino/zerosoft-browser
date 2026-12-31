import AppKit
import BrowserCore

/// Fades the ends of a scrolled tab list where tabs are out of view
/// (`TabStripScroll.fadeStops`): the strip's left and right ends, or the
/// column's top and bottom. A layer mask on the scroll view; none (no
/// offscreen pass) while everything fits.
final class ScrollEdgeFade {
    /// Along the list: true for the column (top to bottom).
    let vertical: Bool
    private let mask = CAGradientLayer()
    /// The stops now shown, from the start of the list (left, or top);
    /// nil: no fade. For tests and the screenshot.
    private(set) var stops: [(location: Double, opacity: Double)]?

    init(vertical: Bool) {
        self.vertical = vertical
        // Unit coordinates of an unflipped layer: y = 1 is the top.
        mask.startPoint = vertical ? CGPoint(x: 0.5, y: 1) : CGPoint(x: 0, y: 0.5)
        mask.endPoint = vertical ? CGPoint(x: 0.5, y: 0) : CGPoint(x: 1, y: 0.5)
    }

    /// `origin`: how far the list is scrolled from its start.
    func update(_ view: NSView, origin: CGFloat, visible: CGFloat, content: CGFloat) {
        let s = TabStripScroll.fadeStops(origin: Double(origin), visibleWidth: Double(visible), contentWidth: Double(content))
        // Scrolling mid-list gives the same stops every event: nothing to redo.
        if let s, let old = stops, view.layer?.mask === mask, mask.frame == view.bounds,
           s.elementsEqual(old, by: { $0.location == $1.location && $0.opacity == $1.opacity }) { return }
        stops = s
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard let s else {
            if view.layer?.mask != nil { view.layer?.mask = nil }
            return
        }
        view.wantsLayer = true
        // A flipped layer (a flipped view's) reads y = 0 as the top.
        let flipped = view.layer?.contentsAreFlipped() ?? false
        if vertical {
            mask.startPoint = CGPoint(x: 0.5, y: flipped ? 0 : 1)
            mask.endPoint = CGPoint(x: 0.5, y: flipped ? 1 : 0)
        }
        mask.frame = view.bounds
        mask.contentsScale = view.window?.backingScaleFactor ?? 2
        mask.colors = s.map { NSColor.black.withAlphaComponent(CGFloat($0.opacity)).cgColor }
        mask.locations = s.map { NSNumber(value: $0.location) }
        if view.layer?.mask !== mask { view.layer?.mask = mask }
    }

    /// `cacheDisplay` ignores layer masks: the screenshot paints the fade
    /// over the list, as the window's background shows through it. `r`
    /// in an unflipped context.
    func paintForCapture(at r: NSRect, appearance: NSAppearance) {
        guard let stops, r.width > 0, r.height > 0 else { return }
        appearance.performAsCurrentDrawingAppearance {
            let bg = NSColor.windowBackgroundColor
            let colors = stops.map { bg.withAlphaComponent(1 - CGFloat($0.opacity)) }
            var locations = stops.map { CGFloat($0.location) }
            // Left to right, or top to bottom (270°: downward when unflipped).
            NSGradient(colors: colors, atLocations: &locations, colorSpace: .sRGB)?.draw(in: r, angle: vertical ? 270 : 0)
        }
    }
}
