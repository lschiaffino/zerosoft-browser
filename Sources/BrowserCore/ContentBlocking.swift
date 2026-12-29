import Foundation

/// Sites where the user turned built-in blocking off, because a page broke.
///
/// - Keyed by the page's site (the top frame's scheme-less host and port, as
///   `MediaSite.key`): with blocking off for a site, every frame on that
///   site's pages loads what it asks for (Brave Shields and Safari's
///   per-website content blockers work the same way). That site embedded
///   in another site's page is still blocked.
/// - Only a page the user is on can be excepted: http(s) with a host. A
///   page can't turn its own blocking off; only the site info popover does.
/// - Memory only, until quit, like the other site answers. A private window
///   starts with blocking on everywhere (`forPrivateWindow`): the safe
///   direction, and the list of sites never crosses between them.
public struct BlockingExceptions: Equatable, Sendable {
    public private(set) var sites: Set<String> = []

    public init() {}

    /// The site key for a page, or nil when it can't be excepted.
    public static func site(_ url: URL?) -> String? {
        guard let url, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }
        let key = MediaSite.key(url)
        return key.isEmpty ? nil : key
    }

    /// Whether the rules stay off for a page at `url`.
    public func isOff(forPage url: URL?) -> Bool {
        guard let site = Self.site(url) else { return false }
        return sites.contains(site)
    }

    /// Turns blocking off (`off: true`) or back on for the page's site.
    /// Returns false (nothing changed) when the page has no site.
    @discardableResult
    public mutating func set(off: Bool, forPage url: URL?) -> Bool {
        guard let site = Self.site(url) else { return false }
        if off { sites.insert(site) } else { sites.remove(site) }
        return true
    }

    /// What a new private window starts with: blocking on everywhere.
    public func forPrivateWindow() -> BlockingExceptions { BlockingExceptions() }
}

/// What the site info popover says about blocking on the page in front.
public enum BlockingStatus {
    /// Shown as "999+" past this.
    public static let maxShown = 999

    /// `blocked`: loads the rules stopped on this page since it committed.
    /// `off`: the page on screen loaded with blocking off; `siteOff`: the
    /// site is excepted now (they differ until the page reloads after the
    /// user changed it in another tab).
    public static func summary(blocked: Int, off: Bool, siteOff: Bool, isPrivate: Bool) -> String {
        if off && !siteOff { return "Blocking is off on this page until it reloads." }
        if off {
            return "Blocking is off for this site \(isPrivate ? "until you close this private window" : "until you quit")."
        }
        switch blocked {
        case ..<1: return "Nothing blocked on this page."
        case 1: return "1 tracker or ad blocked on this page."
        case ...maxShown: return "\(blocked) trackers and ads blocked on this page."
        default: return "\(maxShown)+ trackers and ads blocked on this page."
        }
    }

    public static func toggleTitle(off: Bool) -> String {
        off ? "Turn On Blocking for This Site" : "Turn Off Blocking for This Site"
    }

    public static func toggleToolTip(off: Bool) -> String {
        off ? "Blocks trackers and ads on this site again and reloads the page."
            : "Lets this site load its trackers and ads, for pages that break. Reloads the page."
    }

    /// Counts a blocked load without overflowing (a page can provoke any number).
    public static func adding(_ count: Int) -> Int { count < Int.max ? count + 1 : count }
}
