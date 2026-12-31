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
    public static func content<T>(open: [T], closed: [T], closedLastTab: Bool) -> (tabs: [T], closed: [T])? {
        if !open.isEmpty { return (open, closed) }
        guard closedLastTab, let last = closed.last else { return nil }
        return ([last], Array(closed.dropLast()))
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
