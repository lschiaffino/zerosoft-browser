import Foundation

/// A file or a link dropped on a tab's page from outside it (Finder, Mail,
/// another app), as in Safari and Chrome: when the page doesn't take the
/// drop, it opens. Pure logic, unit-tested; the web view notes the drop and
/// the navigation policy uses it (DropOpen.swift in the app).
///
/// - WebKit starts a main-frame load (a GET, of type "other") for a drop
///   the page didn't take. The first main-frame decision after the drop is
///   the drop's only if it goes to what was dropped, within a second:
///   `match`. Anything else stays under the normal rules (a file page can't
///   send a tab to another file). What opens is the item dropped, never the
///   load's own URL.
/// - Limit: a page that takes the drop itself and at once loads exactly the
///   dropped address gets it opened as if WebKit had: the user's own item,
///   nothing a page could pick. (WebKit doesn't tell the app whether the
///   page took the drop.)
/// - A drag that started in a page (a link on it dragged back onto it) is
///   not a drop "from outside": a page could offer a `file:` link to steer
///   the user into opening a local file. `accepted` drops it.
/// - A dropped file opens with Open File…'s rules (LocalFile): the kinds it
///   opens, with read access to that one file.
/// - Safari, Chrome and Firefox replace the page, losing what was typed
///   into it when the drop misses the page's upload box (Edge always opens
///   a new tab). Here a page holding unsent input keeps it: the drop opens
///   in a new tab (`opensInNewTab`), as on a pinned tab or under a sheet.
public enum DroppedItem {
    /// How long after the drop WebKit's load still counts as the drop's.
    public static let window: TimeInterval = 1

    /// The items of a drop that may open: local files LocalFile opens and
    /// web addresses (http, https). None when the drag came from a page.
    public static func accepted(_ urls: [URL], fromPage: Bool) -> [URL] {
        guard !fromPage else { return [] }
        return urls.filter { url in
            if url.isFileURL { return LocalFile.canOpen(url) }
            let scheme = url.scheme?.lowercased()
            return (scheme == "http" || scheme == "https") && url.host?.isEmpty == false
        }
    }

    /// What a drop on the tab bar opens in a new tab: its first item. A
    /// link dragged from a page may (the usual way to open one in a new
    /// tab), a file dragged from a page may not (a page's `file:` link).
    public static func tabBarItem(_ urls: [URL], fromPage: Bool) -> URL? {
        accepted(urls, fromPage: false).first { !(fromPage && $0.isFileURL) }
    }

    /// At most this many files open from one drop (a whole folder's
    /// selection dropped by mistake stays cheap); the rest are left out.
    public static let maxFiles = 10

    /// The other files of a drop, after `opened` (the item that opened,
    /// on the page or the tab bar): each in a tab of its own behind it, in
    /// the order dropped, without repeats, up to `maxFiles` in all. Only
    /// files (a Finder selection); links open one per drop, as before. None
    /// from a page's drag.
    public static func moreFiles(_ urls: [URL], opened: URL, fromPage: Bool) -> [URL] {
        guard !fromPage else { return [] }
        var seen: Set<String> = [normalized(opened)]
        var out: [URL] = []
        for url in accepted(urls, fromPage: false) where url.isFileURL {
            guard out.count < maxFiles - 1 else { break }
            if seen.insert(normalized(url)).inserted { out.append(url) }
        }
        return out
    }

    /// The dropped item a main-frame load of `url` (with `method`, of a
    /// WebKit "other" type when `isOther`) is WebKit's load for, if it is:
    /// same address, a GET, at most `window` after the drop at `droppedAt`
    /// (uptime seconds).
    public static func match(_ url: URL, method: String?, isOther: Bool, dropped: [URL],
                             droppedAt: TimeInterval, now: TimeInterval) -> URL? {
        guard isOther, (method ?? "GET").uppercased() == "GET", now >= droppedAt, now - droppedAt <= window else { return nil }
        let key = normalized(url)
        return dropped.first { normalized($0) == key }
    }

    /// A page with unsent input (or in Picture in Picture) keeps its tab:
    /// the dropped item opens in a new one. The probe failing counts as
    /// "keep" (a new tab loses nothing). So do a pinned tab (it stays on its
    /// site) and a tab under a sheet (its question stays put).
    public static func opensInNewTab(pageKeepsState: Bool?, isPinned: Bool = false, underSheet: Bool = false) -> Bool {
        isPinned || underSheet || (pageKeepsState ?? true)
    }

    /// File URLs by their standardized path; web URLs with an empty path
    /// as "/" and the host lowercased (how WebKit's load reports them).
    static func normalized(_ url: URL) -> String {
        if url.isFileURL { return "file:" + url.standardizedFileURL.path }
        guard var c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url.absoluteString }
        c.scheme = c.scheme?.lowercased()
        c.host = c.host?.lowercased()
        if c.path.isEmpty { c.path = "/" }
        return c.string ?? url.absoluteString
    }
}
