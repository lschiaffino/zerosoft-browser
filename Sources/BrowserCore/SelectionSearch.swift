import Foundation

/// "Search DuckDuckGo for “…”" / "Go to example.com" for selected text, in
/// the page's and the address bar's right-click menu. It replaces the
/// system's "Search With Google", which hands the text to a system service:
/// the search opens in the default browser with the system's engine, so a
/// selection made in a private window leaves for another app's normal
/// window. Ours opens a tab in this window (private stays private) with
/// this browser's engine, and the title shows what will be searched.
///
/// The selection is page-controlled text: it is cleaned like a paste
/// (PasteAndGo), and script or local addresses get no item.
public enum SelectionSearch {
    /// The engine named in the title (Omnibox searches with it).
    public static let engineName = "DuckDuckGo"

    /// Selections longer than this (UTF-16 units) get no item: the menu
    /// stays quick on a select-all of a long page.
    public static let maxSelection = 64 * 1024

    public struct Item: Equatable, Sendable {
        public let kind: PasteAndGo.Kind
        /// The cleaned text (cut for a search).
        public let text: String
        /// What the new tab opens (the search page for a search).
        public let url: URL
        public let title: String
        /// The whole query when the title shows only its start, else nil.
        public let toolTip: String?
    }

    /// The item for this selection, or nil for none: nothing visible,
    /// too long, or a script, data or local address.
    public static func item(for selection: String?) -> Item? {
        guard let selection, selection.utf16.count <= maxSelection,
              let text = PasteAndGo.cleaned(selection), !PasteAndGo.isRefused(text) else { return nil }
        if let url = Omnibox.address(text) {
            guard let host = url.host, !host.isEmpty else { return nil }
            // The whole address (never its user:password@ part) in the tool
            // tip: text the page hid in the selection can be a path.
            var shown = URLComponents(url: url, resolvingAgainstBaseURL: false)
            shown?.user = nil
            shown?.password = nil
            return Item(kind: .go, text: text, url: url,
                        title: "Go to \(PasteAndGo.shownHost(host, port: url.port, scheme: url.scheme))",
                        toolTip: shown?.url?.absoluteString ?? url.absoluteString)
        }
        let query = cut(text)
        // A search: always the search page, never an address the words
        // happen to form.
        var c = URLComponents(string: "https://duckduckgo.com/")!
        c.queryItems = [URLQueryItem(name: "q", value: query)]
        guard let url = c.url else { return nil }
        let shown = PasteAndGo.shownQuery(query)
        let title = "Search \(engineName) for “\(shown)”"
        return Item(kind: .search, text: query, url: url, title: title, toolTip: shown == query ? nil : query)
    }

    /// A long selection is searched for by its start, cut at a word when
    /// there is one in the last fifth.
    static func cut(_ text: String) -> String {
        guard text.count > PasteAndGo.maxSearch else { return text }
        let head = text.prefix(PasteAndGo.maxSearch)
        if let space = head.lastIndex(of: " "), head.distance(from: head.startIndex, to: space) >= PasteAndGo.maxSearch * 4 / 5 {
            return String(head[..<space])
        }
        return String(head)
    }
}
