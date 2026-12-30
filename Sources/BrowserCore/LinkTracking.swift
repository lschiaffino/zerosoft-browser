import Foundation

/// Link tracking protection: click and e-mail IDs that ad and mail
/// platforms add to links (`?fbclid=…`, `?gclid=…`) so the site you land on
/// (and the platform's scripts on it) can tie the visit to your profile.
/// They are taken out of top-level page addresses before the request goes
/// out, like Safari's Link Tracking Protection (Private Browsing / Advanced
/// Tracking Protection), Firefox's query stripping (Strict) and Brave's
/// query filter. Chrome strips nothing.
///
/// Only identifiers that name one person or one click are removed. Campaign
/// tags that are the same for everyone (`utm_source`, `utm_campaign`, `ref`)
/// stay, as in Safari and Brave: they don't identify you and sites use them
/// to work.
public enum LinkTracking {
    /// Lowercased parameter names. Sources: Firefox's query-stripping list,
    /// Brave's query filter and Safari's Link Tracking Protection.
    public static let parameters: Set<String> = [
        // Ad clicks
        "fbclid", "gclid", "gclsrc", "dclid", "gbraid", "wbraid", "msclkid", "twclid", "ttclid",
        "yclid", "ysclid", "igshid", "igsh", "li_fat_id", "epik", "rb_clickid", "wickedid", "srsltid",
        // E-mail and marketing automation (one value per recipient)
        "mc_eid", "_hsenc", "_hsmi", "__hssc", "__hstc", "__hsfp", "hsctatracking", "mkt_tok",
        "oly_anon_id", "oly_enc_id", "_openstat", "vero_conv", "vero_id", "s_cid",
        "ml_subscriber", "ml_subscriber_hash", "ss_email_id", "bsft_clkid", "bsft_uid",
    ]

    /// Share IDs that only some sites put on their links (`?si=` names who
    /// shared a YouTube video or a Spotify track). Elsewhere `si` is an
    /// ordinary parameter and stays. Keys are hosts or parent domains.
    public static let siteParameters: [String: Set<String>] = [
        "youtube.com": ["si"], "youtu.be": ["si"], "youtube-nocookie.com": ["si"],
        "open.spotify.com": ["si"],
    ]

    /// Spotify pages whose `si` is only the share ID. Jam, Blend and other
    /// invite links may need theirs, so they keep it.
    static let spotifyContentPaths = ["track", "album", "playlist", "episode", "show", "artist"]

    static func siteParameters(forHost host: String?, path: String = "") -> Set<String> {
        guard var h = host?.lowercased(), !h.isEmpty else { return [] }
        if h.hasSuffix(".") { h.removeLast() }
        if h == "open.spotify.com" {
            // /track/…, /intl-es/track/…
            var parts = path.split(separator: "/")
            if parts.first?.hasPrefix("intl-") == true { parts.removeFirst() }
            guard parts.count >= 2, spotifyContentPaths.contains(String(parts[0])) else { return [] }
        }
        while true {
            if let set = siteParameters[h] { return set }
            guard let dot = h.firstIndex(of: ".") else { return [] }
            h = String(h[h.index(after: dot)...])
        }
    }

    public struct Cleaned: Equatable, Sendable {
        public let url: URL
        /// The names taken out, in address order, as they were written.
        public let removed: [String]
        public init(url: URL, removed: [String]) { self.url = url; self.removed = removed }
    }

    /// The same document, another #fragment (or none): a scroll, not a load.
    public static func isFragmentOnly(_ target: URL, from current: URL?) -> Bool {
        guard let current else { return false }
        func base(_ u: URL) -> Substring { let s = u.absoluteString; return s[..<(s.firstIndex(of: "#") ?? s.endIndex)] }
        return target.absoluteString.contains("#") && base(target) == base(current)
    }

    /// `url` without its tracking parameters, or nil when it has none (or
    /// isn't an http(s) address). Everything else is kept byte for byte:
    /// the other parameters, their order and encoding, and the #fragment
    /// (which never reaches the server).
    public static func clean(_ url: URL) -> Cleaned? {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }
        let full = url.absoluteString
        let hashIndex = full.firstIndex(of: "#")
        let beforeFragment = hashIndex.map { String(full[..<$0]) } ?? full
        let fragment = hashIndex.map { String(full[$0...]) } ?? ""
        guard let q = beforeFragment.firstIndex(of: "?") else { return nil }
        let base = String(beforeFragment[..<q])
        let query = beforeFragment[beforeFragment.index(after: q)...]
        let local = siteParameters(forHost: url.host, path: url.path)
        var kept: [Substring] = []
        var removed: [String] = []
        for item in query.split(separator: "&", omittingEmptySubsequences: false) {
            let rawName = item.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
            let name = String(rawName).removingPercentEncoding ?? String(rawName)
            if parameters.contains(name.lowercased()) || local.contains(name.lowercased()) {
                removed.append(name)
            } else {
                kept.append(item)
            }
        }
        guard !removed.isEmpty else { return nil }
        // Nothing left but empty separators ("?&"): no query at all.
        let rest = kept.allSatisfy(\.isEmpty) ? "" : "?" + kept.joined(separator: "&")
        guard let out = URL(string: base + rest + fragment) else { return nil }
        return Cleaned(url: out, removed: removed)
    }

    /// Whether a main-frame navigation may be re-issued without its
    /// tracking parameters: a GET that no form, reload or back/forward made.
    /// A form's GET carries what the user typed; a reload or a history step
    /// goes to an address already on screen (cleaned when it was opened).
    public static func applies(method: String?, isFormOrReloadOrHistory: Bool) -> Bool {
        (method ?? "GET").uppercased() == "GET" && !isFormOrReloadOrHistory
    }

    /// Breaks a site that answers its clean address with a redirect back to
    /// the tracked one: the same address seen again within `window` seconds
    /// goes through as written (once), instead of looping forever.
    public struct LoopGuard: Sendable {
        public static let window: TimeInterval = 5
        private var last: (url: URL, at: TimeInterval)?
        public init() {}

        /// True: clean `url` now. False: it was just cleaned; let it through.
        public mutating func shouldClean(_ url: URL, now: TimeInterval) -> Bool {
            if let last, last.url == url, now - last.at < Self.window {
                self.last = nil
                return false
            }
            last = (url, now)
            return true
        }
    }

    // MARK: Copy Link Without Tracking

    /// The address "Copy Link Without Tracking" puts on the pasteboard, or
    /// nil when the link has nothing to take out (the menu then shows only
    /// Copy Link, so the extra item appears exactly when it differs).
    ///
    /// Beyond the parameters `clean` removes, a link that goes through a
    /// big platform's click-logging redirect (Google results, Facebook,
    /// Instagram, YouTube descriptions) is copied as the address it leads
    /// to: the link a friend opens then skips the redirect that would log
    /// their click too. Only for those fixed hosts and paths, and only when
    /// the target is itself an http(s) address. (The friend also skips the
    /// platform's own link warning page, as with any direct link.)
    public static func linkToCopy(_ url: URL) -> URL? {
        var current = url
        var changed = false
        // Two hops at most (a Google result to a Facebook redirect).
        for _ in 0..<2 {
            guard let inner = redirectTarget(current) else { break }
            current = inner
            changed = true
        }
        if let c = clean(current) {
            current = c.url
            changed = true
        }
        return changed ? current : nil
    }

    /// The address a known click-logging redirect leads to. Refuses (nil)
    /// whenever the copy could differ from where the click goes: two
    /// different targets in the link, a literal `+` (the platforms decode it
    /// as a space), a target with user info (`paypal.com@evil.example`).
    static func redirectTarget(_ url: URL) -> URL? {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              var host = url.host?.lowercased(), url.user == nil, url.password == nil,
              let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let items = comps.queryItems, let raw = comps.percentEncodedQueryItems else { return nil }
        if host.hasSuffix(".") { host.removeLast() }
        let path = url.path
        let keys: [String]
        if isGoogleHost(host), path == "/url" {
            keys = ["url", "q"]
        } else if ["l.facebook.com", "lm.facebook.com", "l.messenger.com"].contains(host), path == "/l.php" {
            keys = ["u"]
        } else if host == "l.instagram.com", path == "/" || path.isEmpty {
            keys = ["u"]
        } else if ["www.youtube.com", "youtube.com", "m.youtube.com"].contains(host), path == "/redirect" {
            keys = ["q"]
        } else {
            return nil
        }
        var targets: [URL] = []
        for key in keys {
            for (item, rawItem) in zip(items, raw) where item.name == key {
                guard let value = item.value, !value.isEmpty else { continue }
                guard rawItem.value?.contains("+") != true,
                      let target = URL(string: value), let s = target.scheme?.lowercased(), s == "http" || s == "https",
                      let h = target.host, !h.isEmpty, target.user == nil, target.password == nil else {
                    // Google's q holds the search words on some links: not a target, not a conflict.
                    if key == "q", keys.count > 1 { continue }
                    return nil
                }
                targets.append(target)
            }
        }
        guard var target = targets.first, targets.allSatisfy({ $0 == target }) else { return nil }
        // A browser carries the link's #fragment over a redirect that has none.
        if let fragment = url.fragment, target.fragment == nil,
           let withFragment = URL(string: target.absoluteString + "#" + fragment) {
            target = withFragment
        }
        return target
    }

    /// google.com, www.google.com.ar, google.co.uk, google.de: Google's own
    /// `google.com`, `google.<cc>`, `google.com.<cc>` and `google.co.<cc>`
    /// forms (not google.evil.com, not a new gTLD like google.top).
    static func isGoogleHost(_ host: String) -> Bool {
        let h = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        guard h.hasPrefix("google.") else { return false }
        let tld = h.dropFirst("google.".count).split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        func cc(_ s: String) -> Bool { s.count == 2 && s.allSatisfy { $0.isASCII && $0.isLetter } }
        switch tld.count {
        case 1: return tld[0] == "com" || cc(tld[0])
        case 2: return (tld[0] == "com" || tld[0] == "co") && cc(tld[1])
        default: return false
        }
    }

    /// Site Info's line, or nil when nothing was removed.
    public static func summary(removed: [String]) -> String? {
        var names: [String] = []
        for n in removed where !names.contains(n) { names.append(n) }
        guard !names.isEmpty else { return nil }
        let shown = names.count > 3 ? names.prefix(3).joined(separator: ", ") + " and \(names.count - 3) more"
            : names.count == 1 ? names[0]
            : names.dropLast().joined(separator: ", ") + " and " + names.last!
        return "Tracking removed from the link: \(shown)."
    }
}
