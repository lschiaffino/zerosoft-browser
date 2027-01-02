import Foundation

/// Whether a page may start playing media by itself, without a click.
/// Safari's three per-site choices; Chrome only has its own engagement
/// heuristic, which a site you visit often learns to get around.
public enum AutoplayPolicy: Int, CaseIterable, Sendable {
    /// Video and audio start on their own, sound and all.
    case allowAll
    /// The default: silent media (muted, or with no sound track) may start
    /// on its own; anything with sound waits for a click on the page.
    case stopWithSound
    /// Nothing starts on its own, not even a muted video.
    case never

    public static let `default`: AutoplayPolicy = .stopWithSound

    /// The menu title, as in Safari's Settings for This Website.
    public var title: String {
        switch self {
        case .allowAll: return "Allow All Auto-Play"
        case .stopWithSound: return "Stop Media with Sound"
        case .never: return "Never Auto-Play"
        }
    }

    /// WebKit's `_WKWebsiteAutoplayPolicy` on `WKWebpagePreferences`
    /// (Default 0, Allow 1, AllowWithoutSound 2, Deny 3). Never 0: the
    /// default would fall back to the web view's configuration.
    public var webKitValue: Int {
        switch self {
        case .allowAll: return 1
        case .stopWithSound: return 2
        case .never: return 3
        }
    }
}

/// The Auto-Play choices the user made per site, until quit (memory only,
/// like the other Site Info answers). Keyed as camera and location grants
/// are (scheme-less host and port), only for http(s) pages.
public struct AutoplayExceptions: Equatable, Sendable {
    public private(set) var sites: [String: AutoplayPolicy] = [:]

    /// More than any person sets by hand; past it the oldest choice is
    /// forgotten, so a script can't grow the set without limit.
    public static let maxSites = 500
    private var order: [String] = []

    public init() {}

    /// The site key for a page, or nil when it can't have its own choice
    /// (start page, local files, about:, data:).
    public static func site(_ url: URL?) -> String? {
        guard let url, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }
        let key = MediaSite.key(url)
        return key.isEmpty ? nil : key
    }

    /// What a page at `url` loads with: its site's choice, or `fallback`
    /// (Settings ▸ General ▸ Auto-Play, for sites without their own).
    public func policy(forPage url: URL?, fallback: AutoplayPolicy = .default) -> AutoplayPolicy {
        guard let site = Self.site(url) else { return fallback }
        return sites[site] ?? fallback
    }

    /// Whether the page's site has a choice of its own (not the default).
    public func hasChoice(forPage url: URL?) -> Bool {
        guard let site = Self.site(url) else { return false }
        return sites[site] != nil
    }

    /// Sets the page's site to `policy`. Choosing what other sites get
    /// (`fallback`, the Settings default) removes the site's entry, so it
    /// follows that setting from then on, as in Safari.
    /// Returns false (nothing changed) when the page has no site.
    @discardableResult
    public mutating func set(_ policy: AutoplayPolicy, forPage url: URL?, fallback: AutoplayPolicy = .default) -> Bool {
        guard let site = Self.site(url) else { return false }
        order.removeAll { $0 == site }
        if policy == fallback {
            sites[site] = nil
        } else {
            sites[site] = policy
            order.append(site)
            while order.count > Self.maxSites { sites[order.removeFirst()] = nil }
        }
        return true
    }

    /// What a new private window starts with: the same choices, so a site
    /// you let play (or silenced) behaves the same; later changes in the
    /// private window stay there. Nothing here says more about you than
    /// the normal windows' set already does.
    public func forPrivateWindow() -> AutoplayExceptions { self }
}
