import AppKit
import BrowserCore
import WebKit

/// Selected text's "Search With Google" (WebKit's page menu and AppKit's
/// text menu) goes through a system service to the default browser and the
/// system's engine, outside a private window. Both are replaced in place by
/// SelectionSearch's item, which opens a tab in front in this window.
enum SelectionSearchMenu {
    static let identifier = NSUserInterfaceItemIdentifier("zs.searchSelection")
    static let webKitSearchIdentifier = NSUserInterfaceItemIdentifier("WKMenuItemIdentifierSearchWeb")
    /// The selection script's own world: the page can't replace
    /// `getSelection` or the field properties it reads.
    static let world = WKContentWorld.world(name: "zerosoft-selection")
    /// How long the page menu waits for the selection before it opens
    /// without a search item (a busy page must not hold the menu).
    static var readTimeout: TimeInterval = 0.5

    /// Whether `item` is the system's web search for a selection.
    static func isSystemSearch(_ item: NSMenuItem) -> Bool {
        if item.identifier == webKitSearchIdentifier { return true }
        guard let action = item.action else { return false }
        return NSStringFromSelector(action).lowercased().contains("searchwith")
    }

    /// The selection in the frame, or in its focused text field (inside
    /// shadow roots too). Never a password field's, nor a field drawn as
    /// dots (`-webkit-text-security`). Capped so a select-all of a long
    /// page stays small.
    static let script = """
    return (() => {
      const cap = \(SelectionSearch.maxSelection + 1);
      let a = document.activeElement;
      while (a && a.shadowRoot && a.shadowRoot.activeElement) a = a.shadowRoot.activeElement;
      if (a && a.tagName === 'INPUT' && String(a.type).toLowerCase() === 'password') return '';
      try {
        const sec = a ? getComputedStyle(a).getPropertyValue('-webkit-text-security') : '';
        if (sec && sec !== 'none') return '';
      } catch (_) { return ''; }
      if (a && (a.tagName === 'INPUT' || a.tagName === 'TEXTAREA')) {
        try {
          const s = a.selectionStart, e = a.selectionEnd;
          if (typeof s === 'number' && typeof e === 'number' && e > s) return String(a.value).slice(s, Math.min(e, s + cap));
        } catch (_) {}
      }
      const sel = getSelection();
      return sel ? sel.toString().slice(0, cap) : '';
    })()
    """

    /// Runs `script` in `frame` in the selection world WITHOUT a user
    /// gesture (`_callAsyncJavaScript:…`): reading the selection never
    /// hands the page an activation to spend on pop-ups or full screen.
    /// Nil when this WebKit lacks the call (no item then).
    static func read(_ wv: WKWebView, frame: WKFrameInfo?, completion: @escaping (String?) -> Void) {
        let sel = NSSelectorFromString("_callAsyncJavaScript:arguments:inFrame:inContentWorld:completionHandler:")
        guard wv.responds(to: sel) else { return completion(nil) }
        typealias Call = @convention(c) (AnyObject, Selector, NSString, NSDictionary, WKFrameInfo?, WKContentWorld,
                                         @escaping @convention(block) (Any?, Error?) -> Void) -> Void
        unsafeBitCast(wv.method(for: sel), to: Call.self)(wv, sel, script as NSString, [:] as NSDictionary, frame, world) { value, error in
            completion(error == nil ? value as? String : nil)
        }
    }

    /// Builds the item, or nil for none.
    static func menuItem(for selection: String?, target: AnyObject, tab: Tab?) -> NSMenuItem? {
        guard let tab, let s = SelectionSearch.item(for: selection) else { return nil }
        let item = NSMenuItem(title: s.title, action: #selector(BrowserWindowController.searchSelection(_:)), keyEquivalent: "")
        item.identifier = identifier
        item.target = target
        item.toolTip = s.toolTip
        item.representedObject = SelectionBox(s, tab: tab)
        return item
    }

    /// Replaces the system's search item with `ours` (or removes it when
    /// there is none), keeping the menu's separators tidy.
    static func replaceSystemSearch(in menu: NSMenu, with ours: NSMenuItem?) {
        guard let first = menu.items.first(where: isSystemSearch) else { return }
        if let ours, !menu.items.contains(where: { $0.identifier == identifier }) {
            menu.insertItem(ours, at: menu.index(of: first))
        }
        menu.items.filter(isSystemSearch).forEach(menu.removeItem)
        tidySeparators(menu)
    }

    static func tidySeparators(_ menu: NSMenu) {
        // Hidden items don't count: a separator next to one still shows.
        var previousWasSeparator = true
        for item in menu.items where !item.isHidden {
            if item.isSeparatorItem, previousWasSeparator { menu.removeItem(item); continue }
            previousWasSeparator = item.isSeparatorItem
        }
        if let last = menu.items.last(where: { !$0.isHidden }), last.isSeparatorItem { menu.removeItem(last) }
    }
}

final class SelectionBox: NSObject {
    let item: SelectionSearch.Item
    /// The tab the menu was built for: the item does nothing once another
    /// tab is in front (a menu can open up to `readTimeout` late).
    weak var tab: Tab?
    init(_ item: SelectionSearch.Item, tab: Tab) { self.item = item; self.tab = tab }
}

extension BrowserWindowController {
    /// The page menu: reads the selection from the clicked frame, then
    /// hands the menu on with our item in place of the system's. Calls
    /// `done` exactly once, at the latest after `readTimeout`.
    func replaceSelectionSearch(in menu: NSMenu, webView: WKWebView, element: AnyObject?, done: @escaping (NSMenu) -> Void) {
        guard menu.items.contains(where: SelectionSearchMenu.isSystemSearch) else { return done(menu) }
        var finished = false
        let tab = tabs.first { $0.webView === webView }
        let finish: (String?) -> Void = { [weak self, weak tab] selection in
            guard !finished else { return }
            finished = true
            let ours = self.flatMap { wc in
                wc.window?.attachedSheet == nil && tab != nil && wc.current === tab
                    ? SelectionSearchMenu.menuItem(for: selection, target: wc, tab: tab) : nil
            }
            SelectionSearchMenu.replaceSystemSearch(in: menu, with: ours)
            done(menu)
        }
        // Without the clicked frame, the wrong document could be read (the
        // top page's selection for a click in a frame): no item then.
        guard let frame = Self.frameInfo(element) else { return finish(nil) }
        DispatchQueue.main.asyncAfter(deadline: .now() + SelectionSearchMenu.readTimeout) { finish(nil) }
        SelectionSearchMenu.read(webView, frame: frame) { finish($0) }
    }

    /// The clicked frame (`hitTestResult.frameInfo`), nil when WebKit can't say.
    static func frameInfo(_ element: AnyObject?) -> WKFrameInfo? {
        guard let element = element as? NSObject, element.responds(to: NSSelectorFromString("hitTestResult")),
              let hit = element.value(forKey: "hitTestResult") as? NSObject,
              hit.responds(to: NSSelectorFromString("frameInfo")) else { return nil }
        return hit.value(forKey: "frameInfo") as? WKFrameInfo
    }

    /// The address bar's menu: its own selected text.
    func replaceSelectionSearch(in menu: NSMenu, editor: NSTextView) {
        let r = editor.selectedRange()
        let text = (editor.string as NSString)
        let selection = r.length > 0 && NSMaxRange(r) <= text.length ? text.substring(with: r) : nil
        let ours = window?.attachedSheet == nil ? SelectionSearchMenu.menuItem(for: selection, target: self, tab: current) : nil
        SelectionSearchMenu.replaceSystemSearch(in: menu, with: ours)
    }

    /// Opens what the item named in a new tab in front, in this window,
    /// the way ⌥Return does (user-info sheet, tracking IDs, HTTPS-only).
    @objc func searchSelection(_ sender: Any?) {
        guard window?.attachedSheet == nil, let box = (sender as? NSMenuItem)?.representedObject as? SelectionBox,
              let tab = box.tab, tab === current else { NSSound.beep(); return }
        go(box.item.url, .newTab(foreground: true))
    }
}
