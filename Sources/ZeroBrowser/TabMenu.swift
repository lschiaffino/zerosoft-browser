import AppKit
import BrowserCore

/// A tab in the tab strip: right-click (or ⌃-click) shows the tab's menu,
/// like Safari's and Chrome's.
final class TabButton: NSButton {
    weak var tab: Tab?
    weak var controller: BrowserWindowController?

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let tab, let controller else { return nil }
        return controller.tabMenu(for: tab)
    }
}

extension BrowserWindowController {
    /// Reload Tab, Duplicate Tab, Mute / Unmute Tab, Pin / Unpin Tab, Close Tab, Close Other Tabs, Close Tabs to
    /// the Right. Built when shown, so it always matches the strip.
    func tabMenu(for tab: Tab) -> NSMenu {
        let menu = NSMenu(title: "Tab")
        menu.autoenablesItems = false
        let i = tabs.firstIndex { $0 === tab } ?? 0
        func add(_ title: String, _ action: Selector, enabled: Bool = true) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = tab
            item.isEnabled = enabled
        }
        add("Reload Tab", #selector(tabMenuReload(_:)))
        add("Duplicate Tab", #selector(tabMenuDuplicate(_:)))
        add(tab.audio.menuTitle, #selector(tabMenuToggleMute(_:)))
        add(tab.isPinned ? "Unpin Tab" : "Pin Tab", #selector(tabMenuTogglePin(_:)))
        menu.addItem(.separator())
        add("Close Tab", #selector(tabMenuClose(_:)))
        let pinned = tabs.map(\.isPinned)
        add("Close Other Tabs", #selector(tabMenuCloseOthers(_:)), enabled: !TabPinning.others(keeping: i, pinned: pinned).isEmpty)
        add("Close Tabs to the Right", #selector(tabMenuCloseRight(_:)), enabled: !TabPinning.toTheRight(of: i, pinned: pinned).isEmpty)
        return menu
    }

    /// The menu's tab, if it is still in this window.
    private func menuTab(_ sender: Any?) -> Tab? {
        guard let tab = (sender as? NSMenuItem)?.representedObject as? Tab, tabs.contains(where: { $0 === tab }) else { return nil }
        return tab
    }

    /// Shows the tab and loads it again. A sleeping tab, or a background tab
    /// whose process died, already reloads by being shown: stopping that load
    /// (reload toggles to stop while loading) would leave it blank.
    @objc func tabMenuReload(_ sender: Any?) {
        guard let tab = menuTab(sender) else { return }
        let reloadsWhenShown = tab !== current && (tab.isSuspended || tab.reloadOnSelect)
        if tab !== current { select(tab) }
        if reloadsWhenShown { return }
        // Already loading: leave that load alone. ⌘R would stop it, and
        // WebKit's reload() would reload the page still on screen instead
        // (re-sending a form result). Crashed or frozen: ⌘R's own paths.
        if tab.crashNotice == nil, !tab.unresponsive.isUnresponsive, tab.liveWebView?.isLoading == true { return }
        reload(nil)
    }

    @objc func tabMenuTogglePin(_ sender: Any?) {
        guard let tab = menuTab(sender) else { return }
        setPinned(tab, !tab.isPinned)
    }

    @objc func tabMenuDuplicate(_ sender: Any?) {
        guard let tab = menuTab(sender) else { return }
        duplicate(tab)
    }

    @objc func tabMenuClose(_ sender: Any?) {
        guard let tab = menuTab(sender) else { return }
        close(tab)
    }

    @objc func tabMenuCloseOthers(_ sender: Any?) {
        guard let tab = menuTab(sender) else { return }
        closeOtherTabs(keeping: tab)
    }

    @objc func tabMenuCloseRight(_ sender: Any?) {
        guard let tab = menuTab(sender), let i = tabs.firstIndex(where: { $0 === tab }) else { return }
        let doomed = TabPinning.toTheRight(of: i, pinned: tabs.map(\.isPinned)).map { tabs[$0] }
        // The tab in front stays in front unless it is one of those closing.
        let show = current.flatMap { cur in doomed.contains { $0 === cur } ? nil : cur } ?? tab
        closeTabs(doomed, showing: show)
    }

    /// File ▸ Close Other Tabs (⌥⌘W), as in Safari.
    @objc func closeOtherTabs(_ sender: Any?) {
        guard let tab = current else { return }
        closeOtherTabs(keeping: tab)
    }

    func closeOtherTabs(keeping tab: Tab) {
        guard let i = tabs.firstIndex(where: { $0 === tab }) else { return }
        let others = TabPinning.others(keeping: i, pinned: tabs.map(\.isPinned))
        guard !others.isEmpty else { NSSound.beep(); return }
        closeTabs(others.map { tabs[$0] }, showing: tab)
    }

    /// Duplicate Tab: a copy right after it, with its back/forward list, in
    /// the same window (a private window's copy stays private). A page that
    /// was the result of a form keeps only its address, so the form is never
    /// sent again.
    func duplicate(_ tab: Tab) {
        guard let i = tabs.firstIndex(where: { $0 === tab }) else { return }
        // The copy is a normal tab (after the pinned block when the original is pinned).
        var copy = tab.closedSnapshot(index: i + 1)
        copy.pinned = false
        select(makeTab(selecting: false, at: i + 1, restoring: copy))
    }

    /// Closes `doomed` (in the order given) after showing `keep`, so the
    /// window never flips through the tabs being closed. Each one can come
    /// back with ⌘⇧T; closing more than that can bring back asks first.
    func closeTabs(_ doomed: [Tab], showing keep: Tab) {
        guard !doomed.isEmpty else { return }
        let count = doomed.count
        // Held weakly while the sheet waits: a tab that closes itself
        // meanwhile (window.close()) must not live on, unseen, until then.
        let refs = doomed.map { WeakTab(tab: $0) }
        let go = { [weak self, weak keep] in
            guard let self, let keep, self.tabs.contains(where: { $0 === keep }) else { return }
            if keep !== self.current { self.select(keep) }
            for t in refs.compactMap(\.tab) where t !== keep { self.close(t) }
        }
        guard TabClosing.needsConfirmation(closing: count, reopenable: reopenableLimit) else { return go() }
        guard let window, window.attachedSheet == nil else { NSSound.beep(); return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Close \(count) tabs?"
        alert.informativeText = "Only the last \(reopenableLimit) can be reopened with Reopen Closed Tab (⇧⌘T)."
        let closeButton = alert.addButton(withTitle: "Close Tabs")
        closeButton.hasDestructiveAction = true
        let cancel = alert.addButton(withTitle: "Cancel")
        closeTabsAlert = alert
        let escape = SheetKeys.escapeCancels(alert, on: window)
        alert.beginSheetModal(for: window) { [weak self] response in
            SheetKeys.remove(escape)
            self?.closeTabsAlert = nil
            if response == .alertFirstButtonReturn { go() }
        }
        // Return is Cancel: closing many tabs is never one key away.
        closeButton.keyEquivalent = ""
        cancel.keyEquivalent = "\r"
    }
}

private struct WeakTab { weak var tab: Tab? }
