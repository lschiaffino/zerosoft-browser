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
        byURL[k] = b.id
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
        return true
    }

    @discardableResult
    public mutating func remove(id: UUID) -> Bookmark? {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return nil }
        byURL[items[i].url] = nil
        return items.remove(at: i)
    }

    /// Puts back a removed bookmark (Undo) at its old position.
    public mutating func restore(_ b: Bookmark, at index: Int) {
        guard byURL[b.url] == nil, !items.contains(where: { $0.id == b.id }), items.count < Self.maxCount else { return }
        items.insert(b, at: min(max(0, index), items.count))
        byURL[b.url] = b.id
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

    // MARK: File

    private enum CodingKeys: String, CodingKey { case version, items }

    public func encoded() throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        e.dateEncodingStrategy = .iso8601
        let data = try e.encode(self)
        guard data.count <= Self.maxFileBytes else { throw CocoaError(.fileWriteOutOfSpace) }
        return data
    }

    /// Parses a bookmarks file. nil for corrupt files or an unknown version
    /// (the caller sets the file aside instead of overwriting it). Every
    /// entry is re-validated: the file could have been edited.
    public static func decode(_ data: Data, now: Date) -> Bookmarks? {
        guard data.count <= maxFileBytes else { return nil }
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        guard let raw = try? d.decode(Bookmarks.self, from: data), raw.version == currentVersion else { return nil }
        var out = Bookmarks()
        var ids = Set<UUID>(), urls = Set<String>()
        for b in raw.items {
            guard out.items.count < maxCount, let k = key(URL(string: b.url)),
                  !ids.contains(b.id), !urls.contains(k) else { continue }
            ids.insert(b.id); urls.insert(k)
            out.items.append(Bookmark(id: b.id, url: k, title: title(b.title, for: k), added: min(b.added, now)))
            out.byURL[k] = b.id
        }
        return out
    }
}
