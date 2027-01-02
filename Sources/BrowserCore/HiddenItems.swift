import Foundation

/// View ▸ Hide Distracting Items: page items the user clicked away, per
/// site, hidden by the engine (a compiled content rule list with
/// `css-display-none`) so the page can't bring them back and they are gone
/// before the next load paints.
///
/// The picker runs in an isolated content world and only reports the
/// clicked element's path as data (`Step`s: tag, id, classes, position).
/// The selector is built and escaped here, never taken from the page, so a
/// hostile id or class (`x, body`) can't widen what is hidden.
///
/// A list of sites with hidden items is a list of sites you visited, so it
/// is kept like zoom: only while history is on, Clear History clears its
/// range, and a site not visited for history's period is forgotten.
/// Pure data, no UI or file I/O.
public struct HiddenItems: Equatable, Sendable {
    public static let currentVersion = 1
    public static let maxSites = 500
    public static let maxItemsPerSite = 50
    public static let maxSteps = 12
    public static let maxClasses = 3
    public static let maxNameLength = 80
    public static let maxFileBytes = 1024 * 1024
    static let maxKeyLength = 253

    /// One element on the path (leaf first) from the clicked item up to an element with
    /// a unique id (or `body`). `nth`: its `:nth-of-type` among siblings.
    public struct Step: Codable, Equatable, Sendable {
        public var tag: String
        public var id: String?
        public var classes: [String]
        public var nth: Int?
        public init(tag: String, id: String? = nil, classes: [String] = [], nth: Int? = nil) {
            self.tag = tag; self.id = id; self.classes = classes; self.nth = nth
        }
    }

    public struct Entry: Codable, Equatable, Sendable {
        public var selectors: [String]
        public var changed: Date
    }

    public private(set) var sites: [String: Entry] = [:]

    public init() {}

    /// The site hides belong to: lowercased host with "www." dropped, no
    /// port (a rule matches a host on any port). nil for anything but
    /// http(s) with a plain host name or IPv4 address (the start page,
    /// `file:`, IPv6 literals: nothing to hide there, or no way to say it).
    public static func siteKey(_ url: URL?) -> String? {
        guard let url, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              var host = url.host?.lowercased(), !host.isEmpty, host.utf8.count <= maxKeyLength else { return nil }
        guard host.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") }) else { return nil }
        if host.hasPrefix("www."), host.count > 4, !host.dropFirst(4).hasPrefix("www.") { host.removeFirst(4) }
        return host
    }

    // MARK: Selectors

    /// `[a-z][a-z0-9-]*`, as HTML tag names (custom elements included).
    static func validTag(_ s: String) -> Bool {
        guard let first = s.unicodeScalars.first, s.count <= 40, ("a"..."z").contains(first) else { return false }
        return s.unicodeScalars.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "-" }
    }

    /// A CSS identifier for any string: letters, digits, `_` and `-` as they
    /// are, everything else (and a leading digit, or a digit after a leading
    /// `-`) as a hex escape. Nothing in the result can end the identifier.
    public static func cssIdentifier(_ s: String) -> String {
        var out = ""
        let scalars = Array(s.unicodeScalars)
        for (i, c) in scalars.enumerated() {
            let isDigit = ("0"..."9").contains(c)
            let plain = ("a"..."z").contains(c) || ("A"..."Z").contains(c) || isDigit || c == "_" || c == "-"
            let leadingDigit = isDigit && (i == 0 || (i == 1 && scalars[0] == "-"))
            if plain && !leadingDigit && !(i == 0 && c == "-" && scalars.count == 1) {
                out.unicodeScalars.append(c)
            } else {
                out += "\\" + String(c.value, radix: 16) + " "
            }
        }
        return out
    }

    /// The selector for a picked element, or nil when the path isn't
    /// usable (empty, too long, a bad tag, empty names, html itself).
    public static func selector(_ path: [Step]) -> String? {
        guard !path.isEmpty, path.count <= maxSteps else { return nil }
        var parts: [String] = []
        for step in path {
            let tag = step.tag.lowercased()
            guard validTag(tag), tag != "html" else { return nil }
            var part = tag
            if let id = step.id {
                guard !id.isEmpty, id.count <= maxNameLength else { return nil }
                part += "#" + cssIdentifier(id)
            }
            for c in step.classes.prefix(maxClasses) {
                guard !c.isEmpty, c.count <= maxNameLength else { return nil }
                part += "." + cssIdentifier(c)
            }
            if let n = step.nth {
                guard n >= 1, n <= 10_000 else { return nil }
                part += ":nth-of-type(\(n))"
            }
            parts.append(part)
        }
        // Hiding body (the whole page) is not an item.
        if parts.count == 1, path[0].tag.lowercased() == "body" { return nil }
        // Anchored at the top, at body or an element with an id: a loose
        // chain (`div:nth-of-type(1)`) would match all over the site.
        guard let top = path.last, top.tag.lowercased() == "body" || top.id != nil else { return nil }
        // The path is leaf first; a selector reads from the top down.
        return parts.reversed().joined(separator: " > ")
    }

    // MARK: Editing

    public func selectors(for url: URL?) -> [String] {
        guard let key = Self.siteKey(url) else { return [] }
        return sites[key]?.selectors ?? []
    }

    public func count(for url: URL?) -> Int { selectors(for: url).count }

    /// Adds the picked element's selector to the URL's site. Returns the
    /// selector when it was added (nil: no site, a bad path, already there,
    /// or the site is full).
    @discardableResult
    public mutating func hide(_ path: [Step], on url: URL?, at date: Date) -> String? {
        guard let key = Self.siteKey(url), let sel = Self.selector(path) else { return nil }
        var e = sites[key] ?? Entry(selectors: [], changed: date)
        guard !e.selectors.contains(sel), e.selectors.count < Self.maxItemsPerSite else { return nil }
        e.selectors.append(sel)
        e.changed = date
        sites[key] = e
        trim()
        return sel
    }

    /// Undo while picking: one selector of the URL's site comes back. The
    /// site goes when it was its last item. Returns whether it was there.
    @discardableResult
    public mutating func unhide(_ selector: String, on url: URL?, at date: Date) -> Bool {
        guard let key = Self.siteKey(url), var e = sites[key],
              let i = e.selectors.lastIndex(of: selector) else { return false }
        e.selectors.remove(at: i)
        e.changed = date
        sites[key] = e.selectors.isEmpty ? nil : e
        return true
    }

    /// View ▸ Show Hidden Items: every item of the URL's site comes back.
    @discardableResult
    public mutating func showAll(on url: URL?) -> Bool {
        guard let key = Self.siteKey(url) else { return false }
        return sites.removeValue(forKey: key) != nil
    }

    public mutating func removeChanges(since date: Date) { sites = sites.filter { $0.value.changed < date } }
    public mutating func removeAll() { sites = [:] }

    @discardableResult
    public mutating func expire(now: Date, keepingDays days: Int = History.retentionDays) -> Bool {
        let cutoff = History.cutoff(now: now, keepingDays: days)
        let before = sites.count
        sites = sites.filter { $0.value.changed >= cutoff }
        return sites.count != before
    }

    /// A visit keeps the site's items from expiring (at most once an hour).
    @discardableResult
    public mutating func touch(_ url: URL?, at date: Date) -> Bool {
        guard let key = Self.siteKey(url), let e = sites[key], date.timeIntervalSince(e.changed) > 3600 else { return false }
        sites[key]?.changed = date
        return true
    }

    public func countChanged(before cutoff: Date) -> Int {
        sites.values.reduce(0) { $0 + ($1.changed < cutoff ? 1 : 0) }
    }

    public var isEmpty: Bool { sites.isEmpty }

    private mutating func trim() {
        guard sites.count > Self.maxSites else { return }
        let drop = sites.sorted { $0.value.changed < $1.value.changed }.prefix(sites.count - Self.maxSites)
        for (k, _) in drop { sites.removeValue(forKey: k) }
    }

    // MARK: Rules

    /// WebKit content-blocker JSON: one `css-display-none` rule per site,
    /// for the site and its www. host only (not other subdomains). nil when
    /// nothing is hidden (no list at all).
    public func rulesJSON() -> String? {
        guard !sites.isEmpty else { return nil }
        let rules: [[String: Any]] = sites.keys.sorted().compactMap { key in
            guard let e = sites[key], !e.selectors.isEmpty else { return nil }
            return [
                "trigger": ["url-filter": ".*", "if-domain": [key, "www." + key]],
                "action": ["type": "css-display-none", "selector": e.selectors.joined(separator: ", ")],
            ]
        }
        guard !rules.isEmpty, let data = try? JSONSerialization.data(withJSONObject: rules, options: [.sortedKeys]) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: File

    private struct File: Codable {
        var version: Int
        var sites: [String: Entry]
    }

    /// Drops the oldest sites until the file fits `maxFileBytes` (decode
    /// refuses a larger one, which would lose everything).
    public mutating func fitFile() {
        // JSON escapes a backslash as two: count each selector that way, plus
        // quotes, commas and the site's own keys (an overestimate).
        func size(_ key: String, _ e: Entry) -> Int {
            e.selectors.reduce(key.utf8.count + 64) { $0 + $1.utf8.count * 2 + 3 }
        }
        var total = sites.reduce(32) { $0 + size($1.key, $1.value) }
        guard total > Self.maxFileBytes else { return }
        for (key, e) in sites.sorted(by: { $0.value.changed < $1.value.changed }) where total > Self.maxFileBytes {
            sites.removeValue(forKey: key)
            total -= size(key, e)
        }
    }

    public func encoded() throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        enc.dateEncodingStrategy = .secondsSince1970
        return try enc.encode(File(version: Self.currentVersion, sites: sites))
    }

    /// nil for an unreadable, oversized or newer file. Only selectors this
    /// type could have built are kept: a bad one would fail the whole
    /// compiled list, a crafted one could hide more than an item.
    public static func decode(_ data: Data, now: Date = Date()) -> HiddenItems? {
        guard data.count <= maxFileBytes else { return nil }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .secondsSince1970
        guard let file = try? dec.decode(File.self, from: data), file.version >= 1, file.version <= currentVersion else { return nil }
        var h = HiddenItems()
        for (key, e) in file.sites {
            guard siteKey(URL(string: "https://\(key)/")) == key else { continue }
            var seen = Set<String>()
            let good = e.selectors.filter { isBuiltSelector($0) && seen.insert($0).inserted }.prefix(maxItemsPerSite)
            guard !good.isEmpty else { continue }
            h.sites[key] = Entry(selectors: Array(good), changed: min(e.changed, now))
        }
        h.trim()
        return h
    }

    /// Whether `s` has the shape `selector(_:)` produces: steps joined by
    /// " > ", each a tag, then `#id`/`.class` identifiers (plain characters
    /// or hex escapes), then an optional `:nth-of-type(n)`.
    private static let selectorPattern: NSRegularExpression? = {
        // An identifier starts with a letter, `_`, `-` and a non-digit, or an escape.
        let esc = #"\\[0-9a-f]{1,6} "#
        let ident = "(?:[A-Za-z_]|-[A-Za-z_-]|-?" + esc + ")(?:[A-Za-z0-9_-]|" + esc + ")*"
        let step = #"[a-z][a-z0-9-]{0,39}(?:#"# + ident + #")?(?:\."# + ident + #"){0,3}(?::nth-of-type\([1-9][0-9]{0,4}\))?"#
        return try? NSRegularExpression(pattern: "^" + step + "(?: > " + step + "){0,\(maxSteps - 1)}$")
    }()

    static func isBuiltSelector(_ s: String) -> Bool {
        guard s.utf8.count <= 4000, let re = selectorPattern,
              re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil else { return false }
        // Never the whole page: not body alone, never html.
        let steps = s.components(separatedBy: " > ")
        let tags = steps.map { $0.prefix { $0.isASCII && ($0.isLowercase || $0.isNumber || $0 == "-") } }
        guard !tags.contains("html"), !(steps.count == 1 && tags[0] == "body") else { return false }
        // Anchored, as `selector(_:)` builds them: body, or an id, at the top
        // (an escaped name never holds a bare `#`).
        return tags[0] == "body" || steps[0].contains("#")
    }
}
