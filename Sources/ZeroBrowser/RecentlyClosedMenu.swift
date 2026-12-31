import AppKit
import BrowserCore

/// A closed tab as a History ▸ Recently Closed item: it reopens in the window
/// it was closed from, whichever window is in front when it is chosen.
final class RecentlyClosedTab: NSObject {
    weak var window: BrowserWindowController?
    let id: UUID
    init(window: BrowserWindowController, id: UUID) { self.window = window; self.id = id }
}

/// Reopen All Tabs: the window whose closed tabs it brings back.
final class RecentlyClosedAll: NSObject {
    weak var window: BrowserWindowController?
    init(window: BrowserWindowController) { self.window = window }
}

extension HistoryMenu: NSMenuItemValidation {
    /// Filled whenever AppKit needs the items (Help ▸ Search, accessibility),
    /// so it is never a stale list; not on each key equivalent lookup (a
    /// keyDown: it has none, and the placeholder row is safe to show).
    /// Opening it always fills it (menuWillOpen).
    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === recentlyClosedMenu, NSApp.currentEvent?.type != .keyDown { fillRecentlyClosed() }
    }

    /// Closed, it keeps nothing: a private window's tab or a forgotten window
    /// never lingers in the menu bar after its window closed or Clear History.
    func menuDidClose(_ menu: NSMenu) {
        if menu === recentlyClosedMenu { clearRecentlyClosed() }
    }

    func clearRecentlyClosed() {
        recentlyClosedMenu.removeAllItems()
        let none = NSMenuItem(title: "No Recently Closed Items", action: nil, keyEquivalent: "")
        none.isEnabled = false
        recentlyClosedMenu.addItem(none)
    }

    /// A tab item is greyed out while its window shows a sheet, as ⇧⌘T is.
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(reopenAllRecentTabs(_:)) {
            guard let ref = item.representedObject as? RecentlyClosedAll, let w = ref.window else { return false }
            // A page may close its own tab while the menu is up: the count follows.
            guard let title = RecentlyClosed.reopenAllTitle(closedTabs: w.closedTabEntries.count) else { return false }
            item.title = title
            return w.window?.attachedSheet == nil
        }
        if item.action == #selector(reopenRecentTab(_:)) {
            guard let ref = item.representedObject as? RecentlyClosedTab, let w = ref.window else { return false }
            return w.window?.attachedSheet == nil
        }
        return true
    }

    /// History ▸ Recently Closed, newest first: the front browser window's
    /// closed tabs and the closed normal windows, in the order ⇧⌘T walks them
    /// (a private window lists only its own tabs). Memory only, like ⇧⌘T.
    /// `front` is for tests; the menu uses the browser window nearest the front.
    func fillRecentlyClosed(front given: BrowserWindowController?? = nil) {
        let menu = recentlyClosedMenu
        menu.removeAllItems()
        let app = NSApp.delegate as? AppDelegate
        let front = given ?? app?.frontBrowserWindow
        let tabs = (front?.closedTabEntries ?? []).map { ($0, $0.closedAt) }
        let windows = (app?.closedWindows.entries ?? []).map { ($0, $0.closedAt) }
        let items = RecentlyClosed.items(tabs: tabs, windows: windows, windowsAllowed: front?.mode.savedInSession ?? true)
        if items.isEmpty {
            let none = NSMenuItem(title: "No Recently Closed Items", action: nil, keyEquivalent: "")
            none.isEnabled = false
            menu.addItem(none)
            return
        }
        for entry in items {
            let item: NSMenuItem
            switch entry {
            case .tab(let c):
                guard let front else { continue }
                item = NSMenuItem(title: Self.title(of: c), action: #selector(reopenRecentTab(_:)), keyEquivalent: "")
                item.representedObject = RecentlyClosedTab(window: front, id: c.id)
                item.toolTip = c.url.map(HostDisplay.displayString)
            case .window(let w):
                let shown = w.tabs.indices.contains(w.selected) ? w.tabs[w.selected] : w.tabs.first
                let name = shown.map(Self.title(of:)) ?? "Window"
                item = NSMenuItem(title: RecentlyClosed.windowTitle(front: name, count: w.tabs.count),
                                  action: #selector(reopenRecentWindow(_:)), keyEquivalent: "")
                item.representedObject = w.id
                item.image = NSImage(systemSymbolName: "macwindow", accessibilityDescription: "Window")
                item.toolTip = w.tabs.map(Self.title(of:)).joined(separator: "\n")
            }
            item.target = self
            menu.addItem(item)
        }
        // Firefox's "Restore All Tabs": every closed tab of this window at once.
        if let front, let title = RecentlyClosed.reopenAllTitle(closedTabs: front.closedTabEntries.count) {
            menu.addItem(.separator())
            let all = NSMenuItem(title: title, action: #selector(reopenAllRecentTabs(_:)), keyEquivalent: "")
            all.representedObject = RecentlyClosedAll(window: front)
            all.target = self
            menu.addItem(all)
        }
    }

    static func title(of c: Tab.Closed) -> String {
        let t = PageTitle.clean(c.title) ?? c.url?.host ?? "Untitled"
        return t.count > 60 ? String(t.prefix(59)) + "…" : t
    }

    @objc func reopenRecentTab(_ sender: NSMenuItem) {
        // Its window may have closed since (its closed tabs went with it).
        guard let ref = sender.representedObject as? RecentlyClosedTab, let w = ref.window, !w.tabs.isEmpty,
              w.window?.attachedSheet == nil, w.reopenClosedTab(id: ref.id) != nil else { NSSound.beep(); return }
        w.window?.makeKeyAndOrderFront(nil)
    }

    @objc func reopenAllRecentTabs(_ sender: NSMenuItem) {
        guard let ref = sender.representedObject as? RecentlyClosedAll, let w = ref.window, !w.tabs.isEmpty,
              w.window?.attachedSheet == nil, w.reopenAllClosedTabs() > 0 else { NSSound.beep(); return }
        w.window?.makeKeyAndOrderFront(nil)
    }

    @objc func reopenRecentWindow(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID,
              (NSApp.delegate as? AppDelegate)?.reopenClosedWindow(id: id) != nil else { NSSound.beep(); return }
    }
}
