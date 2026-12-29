import Foundation

/// Pinned tabs, as in Safari and Chrome: a compact block at the left of the
/// strip that stays put. These rules keep the block whole: pinned tabs are
/// always first, a new tab never lands inside the block, and "Close Other
/// Tabs" / "Close Tabs to the Right" leave pinned tabs alone (closing a
/// pinned tab takes Close Tab on that tab).
public enum TabPinning {
    /// Number of pinned tabs (they are the first ones).
    public static func pinnedCount(_ pinned: [Bool]) -> Int { pinned.prefix { $0 }.count }

    /// Where a tab goes when it is added: `requested` (nil: at the end), kept
    /// inside the pinned block for a pinned tab and after it for any other.
    public static func insertionIndex(requested: Int?, isPinned: Bool, pinned: [Bool]) -> Int {
        let block = pinnedCount(pinned)
        if isPinned { return min(max(0, requested ?? block), block) }
        return min(max(requested ?? pinned.count, block), pinned.count)
    }

    /// Where the tab at `index` moves when it is pinned (to the end of the
    /// pinned block) or unpinned (to the start of the other tabs). Index in
    /// the list without the tab, as `insert(at:)` after `remove(at:)` wants.
    public static func destination(togglingPinOf index: Int, pinned: [Bool]) -> Int {
        guard pinned.indices.contains(index) else { return index }
        var rest = pinned
        rest.remove(at: index)
        return pinnedCount(rest)
    }

    /// Close Other Tabs: every tab but `keep` and the pinned ones (order as
    /// `TabClosing.others`).
    public static func others(keeping keep: Int, pinned: [Bool]) -> [Int] {
        TabClosing.others(keeping: keep, count: pinned.count).filter { !pinned[$0] }
    }

    /// Close Tabs to the Right, skipping pinned tabs.
    public static func toTheRight(of index: Int, pinned: [Bool]) -> [Int] {
        TabClosing.toTheRight(of: index, count: pinned.count).filter { !pinned[$0] }
    }

    /// A pinned tab stays on its site, as in Safari: a link the user clicks
    /// to another host (www. ignored) opens in a new tab instead. Only a
    /// real click (`userClick`: WebKit's gesture flag on a link activation),
    /// a GET, from the page itself (not a frame), between web pages. Typed
    /// addresses, redirects, scripts, forms and back/forward stay in the tab,
    /// so sign-in flows work as before.
    public static func linkOpensNewTab(isPinned: Bool, userClick: Bool, method: String?, fromMainFrame: Bool,
                                       current: URL?, target: URL?) -> Bool {
        guard isPinned, userClick, fromMainFrame, (method ?? "GET").uppercased() == "GET",
              let from = webHost(current), let to = webHost(target) else { return false }
        return from != to
    }

    static func webHost(_ url: URL?) -> String? {
        guard let url, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              var h = url.host?.lowercased(), !h.isEmpty else { return nil }
        while h.hasSuffix(".") { h.removeLast() }
        if h.hasPrefix("www.") { h.removeFirst(4) }
        return h.isEmpty ? nil : h
    }

    /// The strip's label for a pinned tab: the first letter or digit of its
    /// title (uppercased), else of its host, else "•".
    public static func label(title: String?, host: String?) -> String {
        for s in [title, host.map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 }] {
            if let c = s?.first(where: { $0.isLetter || $0.isNumber }) { return String(c).uppercased() }
        }
        return "•"
    }
}
