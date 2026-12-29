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

/// Subresources and frames whose address carries a user name or password
/// (`https://x@tracker.com/t.js`). WebKit loads them, and the filter lists'
/// host rules (`||tracker.com^`) expect the host right after `://`, so a
/// user name in front of it slipped past all of them; and an exception
/// (`@@||cdn.com^`) matched `https://cdn.com:x@tracker.com/`, the
/// exception's host as the user name. Chrome blocks these loads outright
/// (since Chrome 59); so do we, while blocking is on for the page.
///
/// The rules go last in the starter list, a compiled list of its own, so no
/// filter list's exception (`ignore-previous-rules` only reaches its own
/// list) lets one through. Page navigations (the address bar, links in the
/// top frame) are not touched, and neither are a page's loads from its own
/// site when the page's address carries them (`http://user:pw@intranet/`,
/// typed by the user): its relative addresses inherit the user name, and
/// blocking them would break the page.
public enum EmbeddedCredentials {
    /// In a parsed web address, an `@` before the first `/` after `://` is
    /// only ever the end of a user name or password: the path starts with
    /// `/`, and an `@` inside the user name or password is escaped as %40.
    public static let urlFilter = "^[^:]+://+[^/]*@"

    /// Subresources (scripts, images, styles, fonts, media, XHR,
    /// websockets, pings) and frames: from other sites always, from the
    /// page's own site unless the page's address has them too. A page can
    /// send itself to `https://x@its-site/` (a redirect, `location =`), so
    /// that exemption never covers other sites' loads.
    public static var rules: [[String: Any]] {
        let action = ["type": "block"]
        let kinds: [[String: Any]] = [
            ["resource-type": FilterList.subresourceTypes],
            ["resource-type": ["document"], "load-context": ["child-frame"]],
        ]
        return kinds.flatMap { kind -> [[String: Any]] in
            var third = kind, first = kind
            third["url-filter"] = urlFilter
            third["load-type"] = ["third-party"]
            first["url-filter"] = urlFilter
            first["load-type"] = ["first-party"]
            first["unless-top-url"] = [urlFilter]
            return [["trigger": third, "action": action], ["trigger": first, "action": action]]
        }
    }
}

/// While the blocker's rules compile (seconds on a first launch with new
/// lists), the start page shows at once and every other load waits for
/// them: nothing reaches the network unblocked.
public enum BlockingGate {
    /// Whether a navigation to `url` must wait for the rules. Only `about:`
    /// (the start page is local HTML at about:blank, and loads nothing from
    /// the network) goes ahead; a missing address waits too.
    public static func mustWait(_ url: URL?, rulesReady: Bool) -> Bool {
        guard !rulesReady else { return false }
        guard let scheme = url?.scheme?.lowercased() else { return true }
        return scheme != "about"
    }
}
