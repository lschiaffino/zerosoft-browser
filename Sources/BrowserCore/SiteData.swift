import Foundation

/// Cookies and website data (Site Info ▸ Clear Cookies and Site Data…, and
/// the optional part of Clear History).
///
/// WebKit groups a store's data in records named after the registrable
/// domain that owns them ("example.com" for www.example.com, "127.0.0.1",
/// "localhost"). Clearing a site removes only the record for that site,
/// never a parent's: on `user.github.io` the record of `github.io` (if it
/// exists) is another site and stays.
public enum SiteData {
    /// Shared hosting domains: each subdomain is someone else's site (they
    /// are on the Public Suffix List), so their record is never taken for a
    /// subdomain's. Foundation has no public suffix API; these are the
    /// common ones. A suffix missing here still only ever clears the site
    /// the confirmation names.
    static let sharedHostingSuffixes: Set<String> = [
        "github.io", "gitlab.io", "pages.dev", "workers.dev", "netlify.app", "vercel.app", "web.app",
        "firebaseapp.com", "appspot.com", "herokuapp.com", "onrender.com", "fly.dev", "glitch.me",
        "blogspot.com", "wordpress.com", "tumblr.com", "substack.com", "myshopify.com", "azurewebsites.net",
        "cloudfront.net", "s3.amazonaws.com", "ngrok.io", "ngrok-free.app", "repl.co", "codeberg.page",
    ]

    /// The record names (as given) that hold `host`'s data: the most
    /// specific name equal to the host or a parent of it (never a shared
    /// hosting domain's). Empty when the host is empty or nothing matches.
    /// An IP address only matches itself.
    public static func recordNames(forHost host: String, among names: [String]) -> [String] {
        let h = normalize(host)
        guard !h.isEmpty else { return [] }
        let ip = isIPAddress(h)
        var best = ""
        for n in names.map(normalize) where !n.isEmpty && n.count > best.count {
            // A parent must itself look like a site (a dot): never a bare "com".
            let parent = !ip && n.contains(".") && !sharedHostingSuffixes.contains(n) && h.hasSuffix("." + n)
            if h == n || parent { best = n }
        }
        guard !best.isEmpty else { return [] }
        return names.filter { normalize($0) == best }
    }

    /// The record names (as given) that are `siteName`'s, the name the
    /// confirmation showed: what gets cleared is exactly what was named.
    public static func recordNames(named siteName: String, among names: [String]) -> [String] {
        let s = normalize(siteName)
        guard !s.isEmpty else { return [] }
        return names.filter { normalize($0) == s }
    }

    /// The site name shown to the user for a page's host: the record name
    /// when there is one, else the host itself.
    public static func siteName(forHost host: String, among names: [String]) -> String {
        recordNames(forHost: host, among: names).first.map(normalize) ?? normalize(host)
    }

    /// Lowercased, no trailing dot, no IPv6 brackets.
    static func normalize(_ s: String) -> String {
        var t = s.lowercased().trimmingCharacters(in: .whitespaces)
        while t.hasSuffix(".") { t.removeLast() }
        if t.hasPrefix("["), t.hasSuffix("]") { t = String(t.dropFirst().dropLast()) }
        return t
    }

    static func isIPAddress(_ h: String) -> Bool {
        if h.contains(":") { return true }
        return !h.isEmpty && h.allSatisfy { $0.isNumber || $0 == "." }
    }

    /// What kind of data a set of WebKit data types holds, in words.
    public enum Kind: String, CaseIterable, Sendable {
        case cookies, storage, cache

        public var label: String {
            switch self {
            case .cookies: return "cookies"
            case .storage: return "stored data"
            case .cache: return "cached files"
            }
        }
    }

    /// Kinds for WebKit's data type names (`WKWebsiteDataTypeCookies`…).
    /// Unknown names count as stored data.
    public static func kinds(ofTypes types: Set<String>) -> [Kind] {
        var out = Set<Kind>()
        for t in types {
            switch t {
            case "WKWebsiteDataTypeCookies": out.insert(.cookies)
            case "WKWebsiteDataTypeDiskCache", "WKWebsiteDataTypeMemoryCache", "WKWebsiteDataTypeFetchCache",
                 "WKWebsiteDataTypeOfflineWebApplicationCache":
                out.insert(.cache)
            case "WKWebsiteDataTypeHashSalt", "WKWebsiteDataTypeSearchFieldRecentSearches":
                continue // not the site's data
            default: out.insert(.storage)
            }
        }
        return Kind.allCases.filter(out.contains)
    }

    /// Site Info line: "Cookies and stored data on this Mac." / nothing.
    public static func summary(types: Set<String>, isPrivate: Bool) -> String {
        let k = kinds(ofTypes: types).map(\.label)
        let place = isPrivate ? "in this private window" : "on this Mac"
        guard !k.isEmpty else { return "No cookies or site data \(place)." }
        let list: String
        switch k.count {
        case 1: list = k[0]
        case 2: list = "\(k[0]) and \(k[1])"
        default: list = k.dropLast().joined(separator: ", ") + " and " + k.last!
        }
        return list.prefix(1).uppercased() + list.dropFirst() + " stored \(place)."
    }

    // MARK: Manage Website Data (Settings ▸ Privacy)

    /// One site in the list: its record name and what it keeps.
    public struct Row: Equatable, Sendable {
        public let name: String
        public let kinds: [Kind]
        /// "Cookies, stored data and cached files".
        public var detail: String { SiteData.listText(kinds) }
    }

    /// The list for records (WebKit's display name and data type names):
    /// one row per site (names normalized, duplicates merged), only sites
    /// that keep something, matching `query` (case-insensitive part of the
    /// name; blank matches all), sorted by name.
    public static func rows(_ records: [(name: String, types: Set<String>)], matching query: String = "") -> [Row] {
        var merged: [String: Set<String>] = [:]
        for r in records {
            let n = normalize(r.name)
            guard !n.isEmpty else { continue }
            merged[n, default: []].formUnion(r.types)
        }
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return merged.compactMap { name, types -> Row? in
            let k = kinds(ofTypes: types)
            guard !k.isEmpty, q.isEmpty || name.contains(q) else { return nil }
            return Row(name: name, kinds: k)
        }.sorted { $0.name < $1.name }
    }

    /// The record names (as given) behind the rows named `names`.
    public static func recordNames(forRows names: [String], among all: [String]) -> [String] {
        let wanted = Set(names.map(normalize))
        return all.filter { wanted.contains(normalize($0)) }
    }

    static func listText(_ kinds: [Kind]) -> String {
        let k = kinds.map(\.label)
        let list: String
        switch k.count {
        case 0: return ""
        case 1: list = k[0]
        case 2: list = "\(k[0]) and \(k[1])"
        default: list = k.dropLast().joined(separator: ", ") + " and " + k.last!
        }
        return list.prefix(1).uppercased() + list.dropFirst()
    }

    /// Whether Site Info offers clearing for this page: http(s) with a host.
    public static func canClear(url: URL?) -> Bool {
        guard let url, let s = url.scheme?.lowercased(), s == "http" || s == "https" else { return false }
        return !(url.host ?? "").isEmpty
    }
}
