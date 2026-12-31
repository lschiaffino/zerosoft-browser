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
        let open = live.enumerated().map { i, t in t.closedSnapshot(index: i) }
        guard let content = ClosedWindows.content(open: open, closed: closedTabEntries, closedLastTab: closedLastTab) else { return nil }
        let selected = open.isEmpty ? 0 : (live.firstIndex { $0 === current } ?? 0)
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

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(reopenClosedWindow(_:)) { return !closedWindows.isEmpty }
        return true
    }
}
