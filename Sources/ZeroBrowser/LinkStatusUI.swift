import AppKit
import BrowserCore
import WebKit

/// The bubble in the page's bottom corner that says where the link under
/// the pointer goes (see `LinkStatus` for what it says and why). Drawn in
/// `draw(_:)`, so window captures show it as it is; never takes clicks, so
/// the page under it stays usable.
final class LinkStatusBubble: NSView {
    private(set) var line: LinkStatus.Line?
    private var text = NSAttributedString()
    /// Whether the text had to wrap (the fixed part alone doesn't fit).
    private var wraps = false
    /// Held on one link for a moment: the whole address, wrapped (Chrome
    /// widens its bubble the same way). Reset by every new line.
    var expanded = false
    /// Whether the last fit had to shorten the address.
    private(set) var isTruncated = false
    static let inset: CGFloat = 6
    static let padding = NSSize(width: 8, height: 4)

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    override func accessibilityValue() -> Any? { line?.text }

    /// The font size and the bold host, as in Chrome's bubble.
    private static let font = NSFont.systemFont(ofSize: 12)
    private static let bold = NSFont.systemFont(ofSize: 12, weight: .semibold)

    func show(_ line: LinkStatus.Line) {
        self.line = line
        let s = NSMutableAttributedString()
        func add(_ part: String, _ font: NSFont, _ color: NSColor) {
            guard !part.isEmpty else { return }
            s.append(NSAttributedString(string: part, attributes: [.font: font, .foregroundColor: color]))
        }
        // The warning first: neither truncation nor wrapping can hide it.
        if let w = line.warning { add("⚠︎ \(w) · ", Self.bold, .systemOrange) }
        add(line.action ?? "", Self.font, .secondaryLabelColor)
        add(line.lead, Self.font, .labelColor)
        add(line.host, Self.bold, .labelColor)
        add(line.rest, Self.font, .secondaryLabelColor)
        text = s
        expanded = false
        isHidden = false
        setAccessibilityLabel(line.text)
        needsDisplay = true
    }

    func hide() {
        line = nil
        expanded = false
        isHidden = true
    }

    /// Size for at most `maxWidth`: one truncated line when the part before
    /// the path fits, else wrapped on as many lines as it takes (the path
    /// dropped) so the host is always whole.
    func fit(maxWidth: CGFloat) -> NSSize {
        guard let line else { return .zero }
        let avail = max(40, maxWidth - 2 * Self.padding.width)
        let fixedLength = text.length - (line.rest as NSString).length
        let fixed = text.attributedSubstring(from: NSRange(location: 0, length: fixedLength))
        let lineHeight = ceil(Self.bold.ascender - Self.bold.descender + Self.bold.leading)
        wraps = ceil(fixed.size().width) > avail
        isTruncated = wraps ? !line.rest.isEmpty : ceil(text.size().width) > avail
        if expanded {
            wraps = true
            let r = Self.styled(text, wraps: true).boundingRect(with: NSSize(width: avail, height: .greatestFiniteMagnitude),
                                                                options: [.usesLineFragmentOrigin])
            return NSSize(width: ceil(min(r.width, avail)) + 2 * Self.padding.width,
                          height: ceil(r.height) + 2 * Self.padding.height)
        }
        if wraps {
            let r = Self.styled(fixed, wraps: true).boundingRect(with: NSSize(width: avail, height: .greatestFiniteMagnitude),
                                                                 options: [.usesLineFragmentOrigin])
            return NSSize(width: ceil(min(r.width, avail)) + 2 * Self.padding.width,
                          height: ceil(r.height) + 2 * Self.padding.height)
        }
        return NSSize(width: ceil(min(text.size().width, avail)) + 2 * Self.padding.width,
                      height: lineHeight + 2 * Self.padding.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: r, xRadius: 5, yRadius: 5)
        NSColor.windowBackgroundColor.withAlphaComponent(0.97).setFill()
        path.fill()
        NSColor.separatorColor.setStroke()
        path.lineWidth = 1
        path.stroke()
        let textRect = bounds.insetBy(dx: Self.padding.width, dy: Self.padding.height)
        let drawn: NSAttributedString
        if wraps, !expanded, let line {
            let fixedLength = text.length - (line.rest as NSString).length
            drawn = text.attributedSubstring(from: NSRange(location: 0, length: fixedLength))
        } else {
            drawn = text
        }
        Self.styled(drawn, wraps: wraps).draw(with: textRect, options: wraps ? [.usesLineFragmentOrigin]
                                                  : [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }

    private static func styled(_ s: NSAttributedString, wraps: Bool) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = wraps ? .byCharWrapping : .byTruncatingTail
        let out = NSMutableAttributedString(attributedString: s)
        out.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: out.length))
        return out
    }
}

extension BrowserWindowController {
    /// WebKit SPI (WKUIDelegatePrivate): the pointer moved over the page, or
    /// held keys changed. `hitTestResult` is a `_WKHitTestResult`; only its
    /// `absoluteLinkURL` and `linkLabel` (the link's text) are read. Called for every web view of this window:
    /// only the tab in front shows a bubble, from its Reader view while
    /// Reader is on screen (the page under it is covered then).
    @objc(_webView:mouseDidMoveOverElement:withFlags:userInfo:)
    func pageHover(_ webView: WKWebView, element: AnyObject?, flags: UInt, userInfo: AnyObject?) {
        guard webView === hoverableWebView else { return }
        let link = Self.hoverLink(element)
        let mods = NSEvent.ModifierFlags(rawValue: flags)
        // Reader has no ⌥-click download (openReaderLink): ⌥ there opens as usual.
        let inReader = webView === readerViewStorage?.webView
        let keys = LinkStatus.Keys(command: mods.contains(.command), shift: mods.contains(.shift),
                                   option: mods.contains(.option) && !inReader, control: mods.contains(.control))
        let point = webContainer.convert(window?.mouseLocationOutsideOfEventStream ?? .zero, from: nil)
        // Reader's links are all its own page's; a page's, only when WebKit says main frame.
        let mainFrame = inReader || Self.hoverInMainFrame(element)
        updateLinkStatus(link, label: link == nil ? nil : Self.hoverLabel(element), keys: keys,
                         mainFrame: mainFrame, pointer: hoverPointForTest ?? point)
    }

    /// The web view whose links the bubble names: Reader's when it is up.
    var hoverableWebView: WKWebView? {
        if current?.readerHTML != nil, let rv = readerViewStorage, rv.superview != nil { return rv.webView }
        return current?.liveWebView
    }

    /// `_WKHitTestResult.frameInfo.isMainFrame`; false when WebKit can't say.
    static func hoverInMainFrame(_ element: AnyObject?) -> Bool {
        guard let hit = element as? NSObject, hit.responds(to: NSSelectorFromString("frameInfo")),
              let frame = hit.value(forKey: "frameInfo") as? WKFrameInfo else { return false }
        return frame.isMainFrame
    }

    /// `_WKHitTestResult.linkLabel`: the link's text.
    static func hoverLabel(_ element: AnyObject?) -> String? {
        guard let hit = element as? NSObject, hit.responds(to: NSSelectorFromString("linkLabel")),
              let label = hit.value(forKey: "linkLabel") as? String else { return nil }
        // Whole: LinkText skips invisible padding in one pass and stops
        // as soon as the text can't be an address.
        return label
    }

    /// `_WKHitTestResult.absoluteLinkURL`, nil when there's no link or this
    /// WebKit doesn't have it.
    static func hoverLink(_ element: AnyObject?) -> URL? {
        guard let hit = element as? NSObject, hit.responds(to: NSSelectorFromString("absoluteLinkURL")) else { return nil }
        return hit.value(forKey: "absoluteLinkURL") as? URL
    }

    /// View ▸ Hide / Show Status Bar (⌘/), for every window, remembered.
    /// Read once per change, not per mouse move.
    static var showsStatusBar: Bool = BrowserSettings.showsStatusBar(in: AppSettings.defaults)

    @objc func toggleStatusBar(_ sender: Any?) {
        Self.showsStatusBar.toggle()
        BrowserSettings.setShowsStatusBar(Self.showsStatusBar, in: AppSettings.defaults)
        if !Self.showsStatusBar {
            for w in (NSApp.delegate as? AppDelegate)?.windows ?? [self] { w.hideLinkStatus() }
        }
    }

    /// `mainFrame`: the link is in the page itself, where a pinned tab's
    /// rule applies (a frame's links stay in the frame).
    func updateLinkStatus(_ link: URL?, label: String? = nil, keys: LinkStatus.Keys, mainFrame: Bool = false, pointer: NSPoint) {
        guard Self.showsStatusBar else { return }
        linkStatusHideWork?.cancel()
        linkStatusHideWork = nil
        guard let link else {
            // A short grace so moving between two links doesn't flicker.
            let work = DispatchWorkItem { [weak self] in self?.hideLinkStatus() }
            linkStatusHideWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
            return
        }
        // The SPI fires on every move: over the same link with the same
        // keys, only the placement is checked again.
        let pinnedAt = current?.isPinned == true && mainFrame ? current?.committedURL : nil
        let line: LinkStatus.Line
        if let last = linkStatusLast, last.url == link, last.label == label, last.keys == keys, last.pinnedAt == pinnedAt,
           !linkStatus.isHidden {
            line = last.line
        } else {
            line = LinkStatus.line(for: link, label: label, keys: keys,
                                   switchToNewTabs: BrowserSettings.switchToNewTabs(in: AppSettings.defaults), pinnedAt: pinnedAt)
            linkStatusLast = (link, label, keys, pinnedAt, line)
        }
        placeLinkStatus(line, pointer: pointer)
    }

    /// Bottom-left of the page, or bottom-right when the pointer is in the
    /// way there (Chrome does the same).
    private func placeLinkStatus(_ line: LinkStatus.Line, pointer: NSPoint) {
        let bubble = linkStatus
        guard let wv = current?.liveWebView else { return }
        if bubble.superview !== webContainer || webContainer.subviews.last !== bubble {
            bubble.removeFromSuperview()
            bubble.translatesAutoresizingMaskIntoConstraints = true
            webContainer.addSubview(bubble, positioned: .above, relativeTo: nil)
        }
        let changed = bubble.line != line || bubble.isHidden
        if changed {
            bubble.show(line)
            scheduleLinkStatusExpand()
        }
        linkStatusPointer = pointer
        let page = wv.frame
        let inset = LinkStatusBubble.inset
        var refit = changed || linkStatusSize == nil
        // The pointer went onto the wide bubble: back to the short one.
        if bubble.expanded, bubble.frame.insetBy(dx: -8, dy: -8).contains(pointer) {
            bubble.expanded = false
            bubble.needsDisplay = true
            refit = true
        }
        let maxWidth = bubble.expanded ? page.width - 2 * inset : Self.shortBubbleWidth(page)
        let size = refit ? bubble.fit(maxWidth: maxWidth) : linkStatusSize!
        linkStatusSize = size
        let y = webContainer.isFlipped ? page.maxY - inset - size.height : page.minY + inset
        var frame = NSRect(x: page.minX + inset, y: y, width: size.width, height: size.height)
        if frame.insetBy(dx: -8, dy: -8).contains(pointer) {
            frame.origin.x = page.maxX - inset - size.width
        }
        bubble.frame = frame
        linkStatusShownForTest?(bubble)
    }

    /// After `linkStatusExpandDelay` on the same shortened link, show the
    /// whole address, unless the wider bubble would sit under the pointer.
    private func scheduleLinkStatusExpand() {
        linkStatusExpandWork?.cancel()
        let shown = linkStatus.line
        let work = DispatchWorkItem { [weak self] in
            guard let self, let line = self.linkStatus.line, line == shown, !self.linkStatus.isHidden,
                  self.linkStatus.isTruncated, let wv = self.current?.liveWebView else { return }
            let pointer = self.linkStatusPointer ?? .zero
            self.linkStatus.expanded = true
            let page = wv.frame
            let inset = LinkStatusBubble.inset
            let size = self.linkStatus.fit(maxWidth: page.width - 2 * inset)
            let y = self.webContainer.isFlipped ? page.maxY - inset - size.height : page.minY + inset
            let frame = NSRect(x: page.minX + inset, y: y, width: size.width, height: size.height)
            guard !frame.insetBy(dx: -8, dy: -8).contains(pointer) else {
                self.linkStatus.expanded = false
                _ = self.linkStatus.fit(maxWidth: Self.shortBubbleWidth(page))
                return
            }
            self.linkStatus.frame = frame
            self.linkStatusSize = size
            self.linkStatus.needsDisplay = true
            self.linkStatusShownForTest?(self.linkStatus)
        }
        linkStatusExpandWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.linkStatusExpandDelay, execute: work)
    }

    static let linkStatusExpandDelay: TimeInterval = 1.5

    /// The short bubble: half the page (160 to 640 pt), never past its edges.
    static func shortBubbleWidth(_ page: NSRect) -> CGFloat {
        min(max(160, min(page.width / 2, 640)), page.width - 2 * LinkStatusBubble.inset)
    }

    func hideLinkStatus() {
        linkStatusHideWork?.cancel()
        linkStatusHideWork = nil
        linkStatusExpandWork?.cancel()
        linkStatusExpandWork = nil
        linkStatusLast = nil
        linkStatusSize = nil
        linkStatus.hide()
    }
}
