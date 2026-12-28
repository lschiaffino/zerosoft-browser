import Foundation

/// The bookmarks bar under the toolbar (⇧⌘B): the first bookmarks as
/// buttons, in list order, as many as fit; the rest go in a » menu that
/// shows each one's real site, like the Bookmarks menu.
public enum BookmarksBarLayout {
    /// Button titles are cut here (the full name and the site are in the
    /// tooltip and the » menu).
    public static let titleLimit = 24
    /// More than this many buttons are never laid out, however wide the
    /// window: the » menu has the rest.
    public static let maxButtons = 50

    /// How many leading items fit in `available` points, given each item's
    /// width, `spacing` between items and a `chevron` that must fit too
    /// whenever some items are left over. `total`: how many items there are
    /// in all (default `widths.count`; widths are only needed for the ones
    /// that can be laid out).
    public static func fitCount(widths: [Double], total: Int? = nil, available: Double, spacing: Double, chevron: Double) -> Int {
        let total = max(total ?? widths.count, widths.count)
        let capped = Array(widths.prefix(maxButtons))
        // Running width of the first n buttons, spacing included.
        var used = 0.0
        var n = 0
        for w in capped {
            let next = used + (n > 0 ? spacing : 0) + w
            // With items left after this one, the chevron must fit too.
            let leftOver = n + 1 < total
            if next + (leftOver ? spacing + chevron : 0) > available { break }
            used = next
            n += 1
        }
        return n
    }

    /// What a button shows: the name cut to `titleLimit`, or the site when
    /// the name is empty.
    public static func title(_ b: Bookmark) -> String {
        let name = b.title.trimmingCharacters(in: .whitespaces)
        if name.isEmpty { return b.host }
        return Bookmarks.menuTitle(b, limit: titleLimit)
    }

    /// Tooltip and accessibility text: the real site first, then the name in
    /// quotes, so a page titled "PayPal — paypal.com" on another site can't
    /// put a fake site where the real one is read.
    public static func help(_ b: Bookmark) -> String {
        let name = b.title.trimmingCharacters(in: .whitespaces)
        if name.isEmpty || name == b.host { return "\(b.host)\n\(b.url)" }
        return "\(b.host): \u{201C}\(name)\u{201D}\n\(b.url)"
    }
}
