import Foundation

/// Paste and Go / Paste and Search in the address bar's menu, as in Safari
/// and Chrome, but the item names where it goes before anything loads:
/// "Paste and Go to example.com", "Paste and Search for “flights to rome”".
/// What's on the clipboard may not be what the user copied (a page can
/// rewrite a copy), and a password copied a minute ago would otherwise go
/// to the search engine unseen.
///
/// Clipboard text is untrusted: it is cleaned the way Chrome's omnibox
/// cleans a paste, and script or local addresses never get an item.
public enum PasteAndGo {
    /// Clipboard text longer than this (UTF-16 units) gets no item: nobody
    /// pastes 64 KB into an address bar, and the menu stays quick.
    public static let maxClipboard = 64 * 1024
    /// Longest host shown in the title; longer ones keep their end (the
    /// part that says which site it is) after an ellipsis.
    public static let maxHost = 60
    /// Characters of a search query shown in the title (the menu item's
    /// tool tip shows all of it).
    public static let maxQuery = 30
    /// Longest text offered for a search: a query, not a pasted document
    /// whose first words are all the title could show.
    public static let maxSearch = 300
    /// The title when the clipboard can't be read before the item is
    /// chosen (pasteboard privacy): Safari's own wording.
    public static let genericTitle = "Paste and Go"

    public enum Kind: Equatable, Sendable { case go, search }

    public struct Item: Equatable, Sendable {
        public let kind: Kind
        /// The cleaned text, as the address bar would hold it after a paste.
        public let text: String
        /// What the browser opens (the search page for a search).
        public let url: URL
        /// The menu item's title.
        public let title: String
        /// The whole query when the title shows only its start, else nil.
        public var toolTip: String? { kind == .search && title != "Paste and Search for “\(text)”" ? text : nil }
    }

    /// The item for this clipboard text, or nil for no item: nothing
    /// visible, too long, or a script, data or local address.
    public static func item(for clipboard: String?) -> Item? {
        guard let clipboard, clipboard.utf16.count <= maxClipboard,
              let text = cleaned(clipboard), !isRefused(text) else { return nil }
        if let url = Omnibox.address(text) {
            guard let host = url.host, !host.isEmpty else { return nil }
            return Item(kind: .go, text: text, url: url, title: goTitle("Paste and Go to", url: url, host: host))
        }
        guard text.count <= maxSearch, let url = Omnibox.url(for: text) else { return nil }
        return Item(kind: .search, text: text, url: url, title: "Paste and Search for “\(shownQuery(text))”")
    }

    /// One line, no invisible characters:
    /// - bidi controls and invisible format characters (zero-width space,
    ///   soft hyphen, BOM) are removed;
    /// - an address broken across lines is joined back (Chrome's rule),
    ///   other line breaks and tabs become spaces;
    /// - runs of spaces collapse to one and the ends are trimmed.
    static func cleaned(_ raw: String) -> String? {
        var lines: [String] = []
        var line = String.UnicodeScalarView()
        for s in raw.unicodeScalars {
            if isLineBreak(s) { lines.append(String(line)); line = .init(); continue }
            if isBidi(s) || PageTitle.isDropped(s) { continue }
            line.append(s.properties.isWhitespace || s.properties.generalCategory == .control ? " " : s)
        }
        lines.append(String(line))
        let trimmed = lines.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !trimmed.isEmpty else { return nil }
        let joined = trimmed.joined()
        // Joined only when the first line is an address cut in its path
        // (how mail wraps links), so "example.com" over "hunter2" stays two
        // words, a search, instead of a lookup of example.comhunter2.
        let first = trimmed[0].lowercased()
        let wrapped = first.hasPrefix("http://") || first.hasPrefix("https://") || first.contains("/")
        if trimmed.count > 1, wrapped, !joined.contains(" "), Omnibox.address(joined) != nil || isRefused(joined) {
            return joined
        }
        let text = trimmed.joined(separator: " ").split(separator: " ").joined(separator: " ")
        return text.isEmpty ? nil : text
    }

    /// Schemes a paste never opens or searches for: a script, inline data
    /// or something on this Mac (Chrome strips `javascript:` for the same
    /// self-XSS reason; we drop the item, plain Paste still works).
    static let refusedSchemes: Set<String> = ["javascript", "vbscript", "data", "file", "blob", "filesystem", "about"]

    /// Whether the text names a refused scheme. Only ASCII letters count
    /// before the colon, so joiners, spaces or marks inside the word
    /// (`java\u{200D}script:`) don't let it through. Text such as
    /// "About: best pizza" gets no item either; plain Paste still works.
    static func isRefused(_ text: String) -> Bool {
        guard let colon = text.unicodeScalars.firstIndex(of: ":") else { return false }
        let letters = text.unicodeScalars[..<colon].filter { $0.isASCII && $0.properties.isAlphabetic }
        return refusedSchemes.contains(String(String.UnicodeScalarView(letters)).lowercased())
    }

    /// The host as the address bar shows it, with a port other than the
    /// scheme's own and IPv6 in brackets. A long one keeps its end, cut at
    /// a dot when whole labels are left after it.
    static func shownHost(_ host: String, port: Int? = nil, scheme: String? = nil) -> String {
        var h = HostDisplay.displayHost(host.lowercased())
        if h.contains(":"), !h.hasPrefix("[") { h = "[\(h)]" }
        if h.count > maxHost {
            var tail = Substring(h.suffix(maxHost - 1))
            if let dot = tail.firstIndex(of: "."), tail[tail.index(after: dot)...].contains(".") {
                tail = tail[tail.index(after: dot)...]
            }
            h = "…" + tail
        }
        let standard = scheme?.lowercased() == "http" ? 80 : 443
        if let port, port != standard { h += ":\(port)" }
        return h
    }

    /// "<verb> <host>", and when the site is made to pass for a well-known
    /// one, the same warning the link bubble gives: "Paste and Go to
    /// xn--pple-43d.com (⚠︎ looks like apple.com)". The menu is the last
    /// look before the page loads.
    static func goTitle(_ verb: String, url: URL, host: String) -> String {
        let title = "\(verb) \(shownHost(host, port: url.port, scheme: url.scheme))"
        guard let m = Lookalike.match(url: url) else { return title }
        return "\(title) (⚠︎ looks like \(m.site ?? m.name))"
    }

    static func shownQuery(_ text: String) -> String {
        let q = PageTitle.clean(text) ?? text
        return q.count > maxQuery ? String(q.prefix(maxQuery - 1)).trimmingCharacters(in: .whitespaces) + "…" : q
    }

    static func isLineBreak(_ s: Unicode.Scalar) -> Bool {
        switch s.value {
        case 0x0A, 0x0B, 0x0C, 0x0D, 0x85, 0x2028, 0x2029: return true
        default: return false
        }
    }

    static func isBidi(_ s: Unicode.Scalar) -> Bool {
        switch s.value {
        case 0x202A...0x202E, 0x2066...0x2069, 0x200E, 0x200F, 0x061C: return true
        default: return false
        }
    }
}
