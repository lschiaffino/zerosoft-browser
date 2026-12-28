import Foundation

/// One saved page. The title is display text (a page's own title, or what
/// the user typed); `url` is the sanitized form that is loaded when picked.
public struct Bookmark: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public let url: String
    public var title: String
    public let added: Date

    public init(id: UUID = UUID(), url: String, title: String, added: Date) {
        self.id = id; self.url = url; self.title = title; self.added = added
    }

    /// The site as menus show it next to the title: lowercased host
    /// (punycode for international names, so `аpple.com` in Cyrillic reads
    /// `xn--pple-43d.com`, not "apple.com"), no "www.", port kept.
    public var host: String { Bookmarks.siteLabel(url) }
}

/// Local bookmarks: a flat, ordered list kept on this Mac only (no sync, no
/// favicon fetching, no account). Pure data, no UI or file I/O.
///
/// What may be saved follows the session file's rules: http(s) only (no
/// `javascript:` bookmarklets, `file:` or `data:`), credentials and
/// token-looking parameters stripped (`SessionSnapshot.persistableURL`).
/// Titles come from pages, so they are cleaned like history titles (no line
/// breaks, no bidi overrides, capped) and every menu shows the real host
/// beside them: a page titled "PayPal" on another site can't pass as PayPal.
public struct Bookmarks: Codable, Equatable, Sendable {
    public static let currentVersion = 1
    public static let maxCount = 10_000
    public static let maxTitleLength = 300
    /// Larger files are refused before parsing. Sized for the worst file the
    /// writer can produce (10k bookmarks × (2 KB URL + 300 scalars × 4 bytes,
    /// JSON-escaped) ≈ 40 MB); `encoded()` refuses to write past it, so the
    /// browser never writes a file it would refuse to read.
    public static let maxFileBytes = 64 * 1024 * 1024
    public static let maxURLLength = History.maxURLLength

    public var version = currentVersion
    public private(set) var items: [Bookmark] = []
    /// Stored URL → id, so the star's lookup on every page change is O(1)
    /// with 10,000 bookmarks. Not written to the file.
    private var byURL: [String: UUID] = [:]
    /// id → (address as the bar shows it, lowercased name), for address bar
    /// matching without re-parsing every URL on each keystroke. Not stored.
    private var searchText: [UUID: SearchText] = [:]

    struct SearchText: Sendable {
        /// Lowercased address form (a path like /Docs matches "docs").
        var display: String
        var title: String
        var displayBytes: [UInt8]
        /// display + "\n" + title as UTF-8, for byte matching (like history).
        var haystack: [UInt8]
        init(display: String, title: String) {
            let d = (display.removingPercentEncoding ?? display).lowercased()
            self.display = d; self.title = title
            displayBytes = Array(d.utf8)
            haystack = Array((d + "\n" + title).utf8)
        }
        func contains(all terms: [[UInt8]]) -> Bool {
            haystack.withUnsafeBytes { hay in
                terms.allSatisfy { t in t.withUnsafeBytes { memmem(hay.baseAddress, hay.count, $0.baseAddress, $0.count) != nil } }
            }
        }
    }

    private mutating func index(_ b: Bookmark) {
        byURL[b.url] = b.id
        searchText[b.id] = SearchText(display: History.displayForm(b.url), title: b.title.lowercased())
    }

    public static func == (a: Bookmarks, b: Bookmarks) -> Bool { a.version == b.version && a.items == b.items }

    public init() {}

    public var isEmpty: Bool { items.isEmpty }
    public var count: Int { items.count }

    /// The stored form of `url`, or nil if it can't be bookmarked.
    public static func key(_ url: URL?) -> String? {
        guard let s = SessionSnapshot.persistableURL(url), s.utf8.count <= maxURLLength else { return nil }
        return s
    }

    public static func canBookmark(_ url: URL?) -> Bool { key(url) != nil }

    /// The bookmark for this page, if any (same sanitized URL).
    public func bookmark(for url: URL?) -> Bookmark? {
        guard let k = Self.key(url), let id = byURL[k] else { return nil }
        return bookmark(id: id)
    }

    public func bookmark(id: UUID) -> Bookmark? { index(of: id).map { items[$0] } }

    /// Adds `url` at the end, or returns the existing bookmark for it.
    /// nil when the URL can't be bookmarked or the list is full.
    @discardableResult
    public mutating func add(_ url: URL?, title: String?, at now: Date) -> Bookmark? {
        guard let k = Self.key(url) else { return nil }
        if let id = byURL[k], let existing = bookmark(id: id) { return existing }
        guard items.count < Self.maxCount else { return nil }
        let b = Bookmark(url: k, title: Self.title(title, for: k), added: now)
        items.append(b)
        index(b)
        return b
    }

    /// Renames a bookmark. An empty name falls back to the page's address,
    /// so a bookmark never shows as a blank menu item.
    @discardableResult
    public mutating func rename(id: UUID, to title: String?) -> Bool {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return false }
        let t = Self.title(title, for: items[i].url)
        guard t != items[i].title else { return false }
        items[i].title = t
        if let d = searchText[items[i].id]?.display { searchText[items[i].id] = SearchText(display: d, title: t.lowercased()) }
        return true
    }

    @discardableResult
    public mutating func remove(id: UUID) -> Bookmark? {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return nil }
        byURL[items[i].url] = nil
        searchText[items[i].id] = nil
        return items.remove(at: i)
    }

    /// Puts back a removed bookmark (Undo) at its old position.
    public mutating func restore(_ b: Bookmark, at index: Int) {
        guard byURL[b.url] == nil, !items.contains(where: { $0.id == b.id }), items.count < Self.maxCount else { return }
        items.insert(b, at: min(max(0, index), items.count))
        self.index(b)
    }

    public func index(of id: UUID) -> Int? { items.firstIndex { $0.id == id } }

    /// Capped by Unicode scalars, not Characters: one Character can carry
    /// millions of combining marks (a 9 MB "one-letter" page title).
    static func title(_ raw: String?, for url: String) -> String {
        func capped(_ s: String, _ n: Int) -> String { String(String.UnicodeScalarView(s.unicodeScalars.prefix(n))) }
        return History.cleanTitle(raw.map { capped($0, maxTitleLength * 4) }).map { capped($0, maxTitleLength) }
            .flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
            ?? History.displayForm(url)
    }

    /// "https://www.Example.com:8443/x" → "example.com:8443".
    public static func siteLabel(_ url: String) -> String {
        guard let c = URLComponents(string: url) else { return "" }
        var h = History.bareHost(c.url)
        if let port = c.port { h += ":\(port)" }
        return h
    }

    /// A menu title: the bookmark's name capped to `limit` characters. The
    /// host is shown separately (see `siteLabel`) and never truncated away.
    public static func menuTitle(_ b: Bookmark, limit: Int = 60) -> String {
        b.title.count > limit ? String(b.title.prefix(limit - 1)) + "…" : b.title
    }

    // MARK: Address bar

    /// A bookmark matching what was typed, and whether it is a strong match
    /// (the address starts with the query, or a word of the name or address
    /// starts with its first term) or only contains the text somewhere.
    public struct Match: Equatable, Sendable {
        public let bookmark: Bookmark
        public let strong: Bool
    }

    /// Bookmarks matching what was typed in the address bar: every term in
    /// the name or the address (no scheme, no "www.", any case). Address
    /// prefix first, then word prefix, then any match; newest first within
    /// each. A running top `limit` (no sort of every match). Local only.
    public func suggestions(for query: String, limit: Int = 3) -> [Match] {
        let q = History.normalizedQuery(query)
        guard !q.isEmpty, limit > 0 else { return [] }
        let terms = q.split(whereSeparator: \.isWhitespace).map(String.init)
        let termBytes = terms.map { Array($0.utf8) }
        let qBytes = Array(q.utf8)
        // Higher index (newer) wins a tie.
        func better(_ a: (Int, Int), _ b: (Int, Int)) -> Bool { a.0 != b.0 ? a.0 < b.0 : a.1 > b.1 }
        var top: [(rank: Int, index: Int)] = []
        // Newest first: once the list is full, an older item can only win on rank.
        for i in items.indices.reversed() {
            let b = items[i]
            guard let st = searchText[b.id], st.contains(all: termBytes) else { continue }
            // Only the rank-2 floor can't beat a full list: skip the word split.
            let rank: Int
            if st.displayBytes.starts(with: qBytes) { rank = 0 }
            else if top.count == limit, let last = top.last, last.rank <= 1, !better((1, i), (last.rank, last.index)) { continue }
            else if let first = terms.first, History.words(st.title).contains(where: { $0.hasPrefix(first) })
                        || History.words(st.display).contains(where: { $0.hasPrefix(first) }) { rank = 1 }
            else { rank = 2 }
            let item = (rank, i)
            if top.count == limit, let last = top.last, !better(item, (last.rank, last.index)) { continue }
            let at = top.firstIndex { better(item, ($0.rank, $0.index)) } ?? top.count
            top.insert((rank, i), at: at)
            if top.count > limit { top.removeLast() }
        }
        return top.map { Match(bookmark: items[$0.index], strong: $0.rank <= 1) }
    }

    /// The address bar list: strong bookmark matches first (up to
    /// `maxBookmarks`), then history pages that aren't the same page as a
    /// bookmark shown, then weak bookmark matches; `total` rows at most. A
    /// bookmark that merely contains the text doesn't push a page the user
    /// visits daily (and the inline completion's host) down the list.
    public static func merge(bookmarks: [Match], pages: [HistoryEntry], maxBookmarks: Int = 3, total: Int)
        -> (strong: [Bookmark], pages: [HistoryEntry], weak: [Bookmark]) {
        let shown = bookmarks.prefix(min(maxBookmarks, total))
        let strong = shown.filter(\.strong).map(\.bookmark)
        // History rows give way only to bookmark rows that are sure to show;
        // a weak bookmark gives way to its own page already in the list.
        let strongKeys = Set(strong.compactMap { History.key(URL(string: $0.url)) })
        let rest = Array(pages.filter { !strongKeys.contains($0.url) }.prefix(total - strong.count))
        let restKeys = Set(rest.map(\.url))
        let weak = shown.filter { !$0.strong && !restKeys.contains(History.key(URL(string: $0.bookmark.url)) ?? "") }
            .map(\.bookmark).prefix(total - strong.count - rest.count)
        return (strong, rest, Array(weak))
    }

    // MARK: File

    private enum CodingKeys: String, CodingKey { case version, items }

    /// Decoding directly (not through `decode(_:now:)`) still builds the
    /// lookup indexes, so a decoded list never answers "not bookmarked".
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version)
        // Every entry is re-validated (the file could have been edited)
        // before it is indexed: web URLs only, secrets stripped, names
        // cleaned and capped, one entry per id and per page, 10,000 at most.
        for b in try c.decode([Bookmark].self, forKey: .items) {
            guard items.count < Self.maxCount, let k = Self.key(URL(string: b.url)),
                  byURL[k] == nil, searchText[b.id] == nil else { continue }
            let clean = Bookmark(id: b.id, url: k, title: Self.title(b.title, for: k), added: b.added)
            items.append(clean)
            index(clean)
        }
    }

    public func encoded() throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        e.dateEncodingStrategy = .iso8601
        let data = try e.encode(self)
        guard data.count <= Self.maxFileBytes else { throw CocoaError(.fileWriteOutOfSpace) }
        return data
    }

    /// Parses a bookmarks file. nil for corrupt files or an unknown version
    /// (the caller sets the file aside instead of overwriting it). Entries
    /// are re-validated in `init(from:)`.
    public static func decode(_ data: Data, now: Date) -> Bookmarks? {
        guard data.count <= maxFileBytes else { return nil }
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        guard var out = try? d.decode(Bookmarks.self, from: data), out.version == currentVersion else { return nil }
        // Dates from the future are clamped (same id and URL: indexes stay valid).
        for i in out.items.indices where out.items[i].added > now {
            let b = out.items[i]
            out.items[i] = Bookmark(id: b.id, url: b.url, title: b.title, added: now)
        }
        return out
    }
}
