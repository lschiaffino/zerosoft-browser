import Foundation

/// One page in the local browsing history. Titles come from pages and are
/// untrusted display text (capped, control characters removed).
public struct HistoryEntry: Codable, Equatable, Sendable {
    public let url: String
    public var title: String? { didSet { lowerTitle = title?.lowercased() ?? ""; haystack = Self.haystack(searchURL, lowerTitle) } }
    /// Times the page was visited, and how many of those were typed or
    /// picked in the address bar (a stronger signal of intent).
    public var visits: Int
    public var typed: Int
    public var lastVisit: Date

    /// The URL as the address bar list shows it and as queries match it:
    /// no scheme, no leading "www.", lowercased host. Derived once (not
    /// stored on disk) so a keystroke doesn't re-parse 10k URLs.
    public let display: String
    public let host: String
    /// `host` as the list shows it (`münchen.de`; lookalikes stay `xn--`).
    public let displayHost: String
    private(set) var lowerTitle: String
    /// display + "\n" + lowercased title as UTF-8, for fast term matching.
    private(set) var haystack: [UInt8]

    public init(url: String, title: String?, visits: Int, typed: Int, lastVisit: Date) {
        self.url = url; self.title = title; self.visits = visits; self.typed = typed; self.lastVisit = lastVisit
        display = History.displayForm(url)
        host = History.bareHost(URL(string: url))
        displayHost = HostDisplay.displayHost(host)
        lowerTitle = title?.lowercased() ?? ""
        haystack = Self.haystack(Self.searchURL(url: url, display: display, unicodeHost: displayHost != host), lowerTitle)
    }

    /// What queries match on the address side: the shown form, plus the
    /// ASCII form when the host differs (a pasted
    /// `https://xn--mnchen-3ya.de/stadt` still finds `münchen.de/stadt`).
    static func searchURL(url: String, display: String, unicodeHost: Bool) -> String {
        unicodeHost ? display + "\n" + History.displayForm(url, unicode: false) : display
    }
    var searchURL: String { Self.searchURL(url: url, display: display, unicodeHost: displayHost != host) }

    static func haystack(_ display: String, _ title: String) -> [UInt8] { Array((display + "\n" + title).utf8) }

    /// Every term (UTF-8, lowercased) occurs in the URL or the title.
    func matches(_ terms: [[UInt8]]) -> Bool {
        haystack.withUnsafeBytes { hay in
            terms.allSatisfy { t in t.withUnsafeBytes { memmem(hay.baseAddress, hay.count, $0.baseAddress, $0.count) != nil } }
        }
    }

    public static func == (a: HistoryEntry, b: HistoryEntry) -> Bool {
        a.url == b.url && a.title == b.title && a.visits == b.visits && a.typed == b.typed && a.lastVisit == b.lastVisit
    }

    private enum CodingKeys: String, CodingKey { case url, title, visits, typed, lastVisit }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(url: try c.decode(String.self, forKey: .url), title: try c.decodeIfPresent(String.self, forKey: .title),
                  visits: try c.decode(Int.self, forKey: .visits), typed: try c.decode(Int.self, forKey: .typed),
                  lastVisit: try c.decode(Date.self, forKey: .lastVisit))
    }
}

/// Local browsing history behind the address bar's suggestions. Pure data:
/// it never touches the network, and suggestions are computed from this
/// struct alone, so typing in the address bar sends nothing anywhere.
///
/// What is kept follows the session file's rules: http(s) only, credentials
/// and token-looking parameters stripped (`SessionSnapshot.persistableURL`).
public struct History: Codable, Equatable, Sendable {
    public static let currentVersion = 1
    public static let maxEntries = 10_000
    public static let retentionDays = 90
    public static let maxTitleLength = 300
    /// Larger files are ignored before parsing (10k entries ≈ 3 MB).
    public static let maxFileBytes = 8 * 1024 * 1024

    public var version = currentVersion
    /// Keyed by the stored (sanitized) URL string.
    public private(set) var entries: [String: HistoryEntry] = [:]

    public init() {}

    public var isEmpty: Bool { entries.isEmpty }
    public var count: Int { entries.count }

    // MARK: Recording

    /// Records a visit. Returns false (nothing stored) for URLs that are never
    /// kept: non-web schemes, the start page, overlong URLs.
    @discardableResult
    public mutating func record(_ url: URL?, title: String?, typed: Bool, at now: Date) -> Bool {
        guard let key = History.key(url) else { return false }
        if entries[key] == nil, !typed { makeRoomForUntyped(onHostOf: key) }
        var e = entries[key] ?? HistoryEntry(url: key, title: nil, visits: 0, typed: 0, lastVisit: now)
        e.visits += 1
        if typed { e.typed += 1 }
        e.lastVisit = now
        if let t = Self.cleanTitle(title) { e.title = t }
        entries[key] = e
        if entries.count > Self.maxEntries { prune(now: now) }
        return true
    }

    /// Pages per host the user never typed or picked in the address bar. A
    /// page can script "clicks" through endless URLs on its own host; past
    /// this many, its oldest untyped page makes room, so it can't push the
    /// rest of the history out.
    public static let maxUntypedPerHost = 200

    private mutating func makeRoomForUntyped(onHostOf key: String) {
        let host = History.bareHost(URL(string: key))
        var count = 0
        var oldest: HistoryEntry?
        for e in entries.values where e.typed == 0 && e.host == host {
            count += 1
            if oldest == nil || (e.lastVisit, e.url) < (oldest!.lastVisit, oldest!.url) { oldest = e }
        }
        if count >= Self.maxUntypedPerHost, let oldest { entries[oldest.url] = nil }
    }

    /// The page's title arrived after the visit was recorded.
    public mutating func updateTitle(_ url: URL?, title: String?) {
        guard let key = History.key(url), entries[key] != nil, let t = Self.cleanTitle(title) else { return }
        entries[key]?.title = t
    }

    static func cleanTitle(_ title: String?) -> String? {
        // One line, no bidi tricks or invisible text: the same rules as the tab strip.
        PageTitle.clean(title, maxLength: maxTitleLength)
    }

    // MARK: Forgetting

    public mutating func remove(url: String) { entries[url] = nil }

    /// Removes every page visited at or after `date` (a page visited both
    /// before and after it goes too: "Clear last hour" errs on forgetting).
    public mutating func removeVisits(since date: Date) {
        entries = entries.filter { $0.value.lastVisit < date }
    }

    public mutating func removeAll() { entries = [:] }

    /// The oldest last visit kept when pages stay `days` (at most
    /// `retentionDays`; less than one day counts as the cap).
    public static func cutoff(now: Date, keepingDays days: Int) -> Date {
        let d = days >= 1 ? min(days, retentionDays) : retentionDays
        return now.addingTimeInterval(-Double(d) * 86_400)
    }

    /// Pages last visited before `cutoff` (what a shorter period removes now).
    public func countVisited(before cutoff: Date) -> Int {
        entries.values.reduce(0) { $0 + ($1.lastVisit < cutoff ? 1 : 0) }
    }

    /// Drops pages not visited in `days` (Settings ▸ "Remove history items",
    /// never more than `retentionDays`); past `maxEntries`, keeps the most
    /// recently visited 90% (so the sort runs once per 1,000 new pages, not
    /// on every visit). Returns true if anything was dropped.
    @discardableResult
    public mutating func prune(now: Date, keepingDays days: Int = retentionDays) -> Bool {
        let before = entries.count
        let cutoff = Self.cutoff(now: now, keepingDays: days)
        if entries.values.contains(where: { $0.lastVisit < cutoff }) {
            entries = entries.filter { $0.value.lastVisit >= cutoff }
        }
        if entries.count > Self.maxEntries {
            let keep = byKeepPriority().prefix(Self.maxEntries * 9 / 10)
            entries = Dictionary(uniqueKeysWithValues: keep.map { ($0.url, $0) })
        }
        return entries.count != before
    }

    /// Pages the user typed first, then most recent first: what is kept
    /// when something has to go.
    func byKeepPriority() -> [HistoryEntry] {
        entries.values.sorted { a, b in
            if (a.typed > 0) != (b.typed > 0) { return a.typed > 0 }
            return (a.lastVisit, a.url) > (b.lastVisit, b.url)
        }
    }

    /// Drops lowest-priority pages until the file would fit `maxFileBytes`
    /// (estimated in one pass; JSON escapes each "/" so URLs count ×1.3).
    public mutating func trimToFileLimit() {
        let budget = Self.maxFileBytes * 8 / 10
        func size(_ e: HistoryEntry) -> Int { e.url.utf8.count * 13 / 10 + (e.title?.utf8.count ?? 0) + 100 }
        guard entries.values.reduce(0, { $0 + size($1) }) > budget else { return }
        var used = 0
        var keep: [String: HistoryEntry] = [:]
        for e in byKeepPriority() {
            used += size(e)
            if used > budget { break }
            keep[e.url] = e
        }
        entries = keep
    }

    // MARK: Suggestions

    /// Most recent pages first (History menu).
    public func recent(limit: Int) -> [HistoryEntry] {
        Array(entries.values.sorted { ($0.lastVisit, $0.url) > ($1.lastVisit, $1.url) }.prefix(limit))
    }

    /// Pages matching what was typed, best first. Every whitespace-separated
    /// term must appear in the URL (without scheme/www) or the title. An empty
    /// query returns nothing: the list never shows history on a bare focus.
    public func suggestions(for query: String, limit: Int = 8, now: Date) -> [HistoryEntry] {
        let q = Self.normalizedQuery(query)
        guard !q.isEmpty, limit > 0 else { return [] }
        let terms = q.split(whereSeparator: \.isWhitespace).map(String.init)
        let termBytes = terms.map { Array($0.utf8) }
        let better = { (a: (Double, HistoryEntry), b: (Double, HistoryEntry)) in a.0 != b.0 ? a.0 > b.0 : a.1.url < b.1.url }
        // Best `limit` kept sorted as we go (no sort of every match).
        var top: [(Double, HistoryEntry)] = []
        for e in entries.values where e.matches(termBytes) {
            var score = Self.frecency(e, now: now)
            if e.display.utf8.starts(with: q.utf8) {
                score *= 3
            } else if let first = terms.first, Self.words(e.lowerTitle).contains(where: { $0.hasPrefix(first) })
                        || Self.words(e.display).contains(where: { $0.hasPrefix(first) }) {
                score *= 1.5
            }
            let item = (score, e)
            if top.count == limit, let last = top.last, !better(item, last) { continue }
            let at = top.firstIndex { better(item, $0) } ?? top.count
            top.insert(item, at: at)
            if top.count > limit { top.removeLast() }
        }
        return top.map(\.1)
    }

    /// Safari-style inline completion: the rest of the best visited host that
    /// starts with what was typed ("git" → "hub.com"), or nil. Only whole
    /// hosts are completed, and only when the query has no space or path.
    public func inlineCompletion(for query: String, now: Date) -> String? {
        let q = Self.normalizedQuery(query)
        guard !q.isEmpty, !q.contains(where: { $0.isWhitespace || $0 == "/" || $0 == "?" || $0 == "#" }) else { return nil }
        // Only hosts the user typed or picked in the address bar at least once
        // (Chrome's rule), scored by their best page, not the sum: a page that
        // loops through many URLs on its host can't win the completion.
        var best: (Double, String)?
        var hostScores: [String: Double] = [:]
        for e in entries.values where e.typed > 0 {
            // As written ("münch" → "en.de"); the ASCII form still completes
            // what was typed in it ("xn--mnch" → "en-3ya.de").
            let h = e.displayHost.utf8.starts(with: q.utf8) ? e.displayHost : e.host
            guard h.utf8.count > q.utf8.count, h.utf8.starts(with: q.utf8) else { continue }
            hostScores[h] = max(hostScores[h] ?? 0, Self.frecency(e, now: now))
        }
        for (h, s) in hostScores where best == nil || s > best!.0 || (s == best!.0 && h < best!.1) { best = (s, h) }
        guard let host = best?.1 else { return nil }
        // Cut where the bytes matched (a Character count could differ); never
        // in the middle of a character (`ह` + `ि…`): no completion then.
        let rest = String(decoding: host.utf8.dropFirst(q.utf8.count), as: UTF8.self)
        if let first = rest.unicodeScalars.first,
           [.nonspacingMark, .spacingMark, .enclosingMark].contains(first.properties.generalCategory)
            || first.properties.isGraphemeExtend || first.value == 0x200D { return nil }
        return rest
    }

    /// (visits + 2 × typed) × recency weight.
    static func frecency(_ e: HistoryEntry, now: Date) -> Double {
        let days = max(0, now.timeIntervalSince(e.lastVisit) / 86_400)
        let recency: Double = days < 4 ? 1 : days < 14 ? 0.7 : days < 31 ? 0.5 : days < 91 ? 0.3 : 0.1
        return Double(e.visits + 2 * e.typed) * recency
    }

    static func words(_ s: String) -> [Substring] {
        s.split { !$0.isLetter && !$0.isNumber }
    }

    /// Lowercased, trimmed, without a leading scheme or "www." — so
    /// "https://www.Git" and "git" mean the same thing.
    public static func normalizedQuery(_ query: String) -> String {
        // NFC, as hosts are shown: a pasted decomposed "mu\u{308}nchen" matches.
        var q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().precomposedStringWithCanonicalMapping
        for p in ["https://", "http://"] where q.hasPrefix(p) { q.removeFirst(p.count) }
        if q.hasPrefix("www.") { q.removeFirst(4) }
        return q
    }

    static func bareHost(_ url: URL?) -> String {
        var h = url?.host?.lowercased() ?? ""
        if h.hasPrefix("www.") { h.removeFirst(4) }
        return h
    }

    /// "https://www.Example.com/a?b" → "example.com/a?b"; a bare root drops its "/".
    /// International names read as written (`münchen.de/stadt`) unless they
    /// could pass for another site, which stay `xn--` (`HostDisplay`, the
    /// address bar's rule).
    public static func displayForm(_ s: String, unicode: Bool = true) -> String {
        guard let c = URLComponents(string: s) else { return s.lowercased() }
        var out = unicode ? HostDisplay.displayHost(bareHost(c.url)) : bareHost(c.url)
        if let port = c.port { out += ":\(port)" }
        let path = c.percentEncodedPath
        if path != "/" { out += path }
        if let q = c.percentEncodedQuery { out += "?" + q }
        return out
    }

    // MARK: Encoding

    private enum CodingKeys: String, CodingKey { case version, entries }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version)
        let list = try c.decode([HistoryEntry].self, forKey: .entries)
        entries = Dictionary(list.map { ($0.url, $0) }, uniquingKeysWith: { a, b in a.lastVisit >= b.lastVisit ? a : b })
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(version, forKey: .version)
        try c.encode(entries.values.sorted { $0.url < $1.url }, forKey: .entries)
    }

    /// Parses a history file. Nil for corrupt files or an unknown version.
    /// Every entry is re-validated: the file could have been edited.
    public static func decode(_ data: Data, now: Date, keepingDays days: Int = retentionDays) -> History? {
        guard let raw = try? JSONDecoder().decode(History.self, from: data), raw.version == currentVersion else { return nil }
        var h = History()
        for e in raw.entries.values {
            guard let k = Self.key(URL(string: e.url)), e.visits > 0 else { continue }
            let clean = HistoryEntry(url: k, title: cleanTitle(e.title), visits: min(e.visits, 1_000_000),
                                     typed: min(max(0, e.typed), e.visits), lastVisit: min(e.lastVisit, now))
            if let old = h.entries[k], old.lastVisit >= clean.lastVisit { continue }
            h.entries[k] = clean
        }
        h.prune(now: now, keepingDays: days)
        return h
    }

    /// The URL as stored: `SessionSnapshot.persistableURL` (web only, no
    /// credentials or secret parameters) without the fragment, so `page#a`
    /// and `page#b` are one entry.
    public static func key(_ url: URL?) -> String? {
        guard let s = SessionSnapshot.persistableURL(url), var c = URLComponents(string: s) else { return nil }
        c.fragment = nil
        guard let k = c.url?.absoluteString, k.utf8.count <= maxURLLength else { return nil }
        return k
    }

    /// Longer URLs (tracking blobs, padded attacks) are not kept: 10k entries
    /// stay a few MB.
    public static let maxURLLength = 2048

    /// The file contents, dropping the least recently visited pages until
    /// it fits `maxFileBytes`, so the next launch never rejects it as oversized.
    public func encodedForFile() throws -> Data {
        var h = self
        h.trimToFileLimit()
        while true {
            let data = try h.encoded()
            // The estimate has headroom; this loop is only a safety net.
            if data.count <= Self.maxFileBytes || h.entries.isEmpty { return data }
            let keep = h.byKeepPriority().prefix(h.entries.count * 9 / 10)
            h.entries = Dictionary(uniqueKeysWithValues: keep.map { ($0.url, $0) })
        }
    }

    public func encoded() throws -> Data { try JSONEncoder().encode(self) }
}
