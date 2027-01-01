import AppKit
import BrowserCore

/// A normal window closed this session: its tabs (with their back/forward
/// history), the tab in front, where it was and its own closed tabs. Kept in
/// memory only; a private window is never kept.
struct ClosedWindow {
    let tabs: [Tab.Closed]
    let selected: Int
    let frame: NSRect
    let closedTabs: [Tab.Closed]
    var closedAt = Date()
    /// Which one Search Tabs reopens.
    var id = UUID()
}

extension BrowserWindowController {
    /// What this window leaves to reopen as it closes, or nil (private,
    /// merged into another window, its last tab moved out).
    func closedWindowSnapshot() -> ClosedWindow? {
        guard mode.savedInSession else { return nil }
        let live = tabs.filter { !$0.closing }
        let open = live.enumerated().map { i, t in closedEntry(t, index: i) }
        // Close Group on a window of only that group: the whole group is its content.
        let last = open.isEmpty ? TabGroups.reopenCount(batches: closedTabEntries.map(\.batch)) : 1
        guard var content = ClosedWindows.content(open: open, closed: closedTabEntries, closedLastTab: closedLastTab,
                                                  lastCount: last) else { return nil }
        var selected = live.firstIndex { $0 === current } ?? 0
        if open.isEmpty {
            // Back in strip order, the one closed last in front.
            let r = ClosedWindows.reassembled(indices: content.tabs.map(\.index))
            content.tabs = r.order.map { content.tabs[$0] }
            selected = r.front
        }
        // A full-screen window's frame is the whole screen: it reopens in the default place instead.
        let frame = window.map { $0.styleMask.contains(.fullScreen) ? .zero : $0.frame } ?? .zero
        return ClosedWindow(tabs: content.tabs, selected: selected, frame: frame, closedTabs: content.closed)
    }

    /// The window's closed tabs come back with it (⇧⌘T keeps working there).
    func restoreClosedTabs(_ entries: [Tab.Closed]) { entries.forEach { pushClosedTab($0) } }

    /// File ▸ Reopen Closed Tab says which one ⇧⌘T brings back.
    var reopenTarget: ClosedWindows.Target? {
        ClosedWindows.next(lastTab: closedTabEntries.last?.closedAt,
                           lastWindow: (NSApp.delegate as? AppDelegate)?.closedWindows.entries.last?.closedAt,
                           windowAllowed: mode.savedInSession)
    }
}

extension AppDelegate: NSMenuItemValidation {
    /// History ▸ Reopen Last Closed Window, and ⇧⌘T when a window closed
    /// after this window's last closed tab (as in Chrome).
    @objc func reopenClosedWindow(_ sender: Any?) {
        guard let closed = closedWindows.pop() else { NSSound.beep(); return }
        reopen(closed)
    }

    /// Search Tabs ▸ Recently Closed: one chosen closed window.
    @discardableResult func reopenClosedWindow(id: UUID) -> BrowserWindowController? {
        guard let i = closedWindows.entries.firstIndex(where: { $0.id == id }), let closed = closedWindows.remove(at: i) else { return nil }
        return reopen(closed)
    }

    @discardableResult private func reopen(_ closed: ClosedWindow) -> BrowserWindowController {
        let wc = BrowserWindowController(initialURL: nil, reopening: closed)
        if let f = ClosedWindows.frame(closed.frame, screens: NSScreen.screens.map(\.visibleFrame)) {
            wc.window?.setFrame(f, display: false)
        }
        show(wc)
        wc.window?.makeKeyAndOrderFront(nil)
        return wc
    }

    /// Clear History: closed windows go too (their tabs keep their history).
    func forgetClosedWindows() {
        closedWindows = ClosedTabStack(limit: ClosedWindows.limit)
        // A Search Tabs list that is up drops their rows now.
        NotificationCenter.default.post(name: .browserTabsChanged, object: self)
    }

    /// ⇧⌘T with no browser window in front (Settings, the About panel):
    /// it reaches here, not a window. The frontmost browser window decides,
    /// as if it were in front; with none, the last closed window comes back.
    @objc func reopenClosedTab(_ sender: Any?) {
        if let w = frontBrowserWindow {
            // A sheet on it (print, a page dialog): nothing opens behind it.
            guard w.window?.attachedSheet == nil else { NSSound.beep(); return }
            w.reopenClosedTab(sender)
        } else { reopenClosedWindow(sender) }
    }

    /// The browser window nearest the front (NSApp.orderedWindows is front to
    /// back), never one that is closing (no tabs left, still in `windows` for a turn).
    var frontBrowserWindow: BrowserWindowController? {
        let live = windows.filter { $0.window?.isVisible == true && !$0.tabs.isEmpty }
        let ordered = NSApp.orderedWindows.compactMap { $0.windowController as? BrowserWindowController }
        return ordered.first { w in live.contains { $0 === w } } ?? live.last
    }

    /// The browser window nearest the front that isn't private (Show All
    /// History opens normal history there, never in a private window).
    var frontNormalWindow: BrowserWindowController? {
        let live = windows.filter { $0.window?.isVisible == true && !$0.tabs.isEmpty && !$0.isPrivate }
        let ordered = NSApp.orderedWindows.compactMap { $0.windowController as? BrowserWindowController }
        return ordered.first { w in live.contains { $0 === w } } ?? live.last
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(reopenClosedWindow(_:)) { return !closedWindows.isEmpty }
        if item.action == #selector(reopenClosedTab(_:)) {
            if let w = frontBrowserWindow { return w.window?.attachedSheet == nil && w.validateMenuItem(item) }
            item.title = "Reopen Closed Window"
            return !closedWindows.isEmpty
        }
        return true
    }
}
