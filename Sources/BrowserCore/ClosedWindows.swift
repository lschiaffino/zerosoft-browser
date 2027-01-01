import CoreGraphics
import Foundation

/// Reopen Closed Window: what ⇧⌘T brings back and where a reopened window
/// goes. Closed windows are kept in memory only, like closed tabs; a private
/// window is never kept.
public enum ClosedWindows {
    /// How many closed windows can come back (Chrome keeps 25 entries, tabs
    /// and windows together; a window is heavier, so fewer).
    public static let limit = 10

    public enum Target: Equatable, Sendable { case tab, window }

    /// ⇧⌘T, as in Chrome: whichever was closed last — this window's last
    /// closed tab or the app's last closed window. `windowAllowed` is false
    /// in a private window (it only brings back its own tabs).
    public static func next(lastTab: Date?, lastWindow: Date?, windowAllowed: Bool = true) -> Target? {
        let window = windowAllowed ? lastWindow : nil
        switch (lastTab, window) {
        case (nil, nil): return nil
        case (.some, nil): return .tab
        case (nil, .some): return .window
        case let (t?, w?): return w > t ? .window : .tab
        }
    }

    /// The tabs a closing window leaves to reopen. `open`: its tabs, in
    /// order. `closedLastTab`: it closes because its last tab was closed
    /// (⌘W on it, or a page closing the tab it opened, which is a closed tab
    /// too, as in Chrome): that tab, the newest of `closed`, is the window's
    /// content. Anything else with no tabs (merged into another window, its
    /// last tab moved out) leaves nothing to reopen.
    /// Returns the window's tabs and the closed tabs it keeps, or nil.
    /// `lastCount`: how many of the newest closed tabs closed together as
    /// the window's last (Close Group on a window holding only that group):
    /// all of them are its content, oldest first.
    public static func content<T>(open: [T], closed: [T], closedLastTab: Bool, lastCount: Int = 1) -> (tabs: [T], closed: [T])? {
        if !open.isEmpty { return (open, closed) }
        guard closedLastTab, !closed.isEmpty else { return nil }
        let k = min(max(1, lastCount), closed.count)
        return (Array(closed.suffix(k)), Array(closed.dropLast(k)))
    }

    /// Closed tabs put back in strip order: each, newest first, inserted
    /// at the index it had when it closed (clamped), as ⇧⌘T would.
    /// Returns the order (positions in `closedOldestFirst`) and where the
    /// newest one ends up (it was the last to close: the tab in front).
    public static func reassembled(indices closedOldestFirst: [Int]) -> (order: [Int], front: Int) {
        var order: [Int] = []
        for k in closedOldestFirst.indices.reversed() {
            order.insert(k, at: min(max(0, closedOldestFirst[k]), order.count))
        }
        return (order, order.firstIndex(of: closedOldestFirst.count - 1) ?? 0)
    }

    /// The selected tab's index, clamped into `count` tabs.
    public static func selected(_ index: Int, count: Int) -> Int {
        count > 0 ? min(max(0, index), count - 1) : 0
    }

    /// Where the reopened window goes: its old frame if at least
    /// `minVisible` points of it each way are on a screen now, else nil
    /// (the caller leaves it where a new window goes).
    public static func frame(_ saved: CGRect, screens: [CGRect], minVisible: CGFloat = 100) -> CGRect? {
        guard saved.width > 0, saved.height > 0, saved.minX.isFinite, saved.minY.isFinite else { return nil }
        let fits = screens.contains { s in
            let i = s.intersection(saved)
            return !i.isNull && i.width >= min(minVisible, saved.width) && i.height >= min(minVisible, saved.height)
        }
        return fits ? saved : nil
    }
}

/// History ▸ Recently Closed: what the submenu lists, newest first.
public enum RecentlyClosed {
    /// How many items the submenu shows.
    public static let limit = 15

    public enum Item<Tab, Window> {
        case tab(Tab)
        case window(Window)
    }

    /// The front window's closed tabs and the app's closed windows, mixed in
    /// the order they closed, newest first (the order ⇧⌘T walks them back; a
    /// tie keeps the tab first, as ⇧⌘T does). `windowsAllowed` is false in a
    /// private window: it lists only its own tabs, never a normal window.
    public static func items<Tab, Window>(tabs: [(Tab, Date)], windows: [(Window, Date)],
                                          windowsAllowed: Bool = true, limit: Int = limit) -> [Item<Tab, Window>] {
        var t = tabs.sorted { $0.1 > $1.1 }[...]
        var w = (windowsAllowed ? windows : []).sorted { $0.1 > $1.1 }[...]
        var out: [Item<Tab, Window>] = []
        while out.count < max(0, limit), !(t.isEmpty && w.isEmpty) {
            if let tab = t.first, w.first.map({ tab.1 >= $0.1 }) ?? true {
                out.append(.tab(tab.0)); t = t.dropFirst()
            } else if let win = w.first {
                out.append(.window(win.0)); w = w.dropFirst()
            }
        }
        return out
    }

    /// A closed window's item: its front tab, and how many more it holds.
    public static func windowTitle(front: String, count: Int, maxLength: Int = 50) -> String {
        let name = front.count > maxLength ? String(front.prefix(maxLength - 1)) + "…" : front
        switch count {
        case ...1: return name
        case 2: return "\(name) and 1 More Tab"
        default: return "\(name) and \(count - 1) More Tabs"
        }
    }

    /// The last item, as Firefox's "Restore All Tabs": only when there is
    /// more than one closed tab to bring back (one is the item above it).
    public static func reopenAllTitle(closedTabs: Int) -> String? {
        closedTabs >= 2 ? "Reopen All \(closedTabs) Tabs" : nil
    }
}
