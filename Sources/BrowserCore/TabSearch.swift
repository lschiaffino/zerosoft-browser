import Foundation

/// Search Tabs (⇧⌘A): which open and recently closed tabs match what the
/// user typed, best first. Pure and in memory: it reads only the title and
/// address the tab strip already shows, so no page runs any script and a
/// sleeping tab stays asleep while you search.
public enum TabSearch {
    /// One tab as the search sees it.
    public struct Item<ID: Hashable>: Equatable {
        public var id: ID
        public var title: String
        public var url: URL?
        /// Last time the tab was in front (the tab in front: now).
        public var lastActive: Date
        /// Title and address as matched, folded once when the list opens
        /// (folding every title on every keystroke cost 15 ms at 1,000 tabs).
        let foldedTitle: String
        let foldedAddress: String
        /// The tab group it is in, as the list names it ("Group Work",
        /// "Blue group"), "" for none: a group's name finds its tabs, also the
        /// ones a collapsed group hides.
        let foldedGroup: String

        public init(id: ID, title: String, url: URL?, lastActive: Date, group: String = "") {
            self.id = id; self.title = title; self.url = url; self.lastActive = lastActive
            foldedTitle = TabSearch.fold(String(title.prefix(TabSearch.maxTitleLength)))
            foldedAddress = TabSearch.address(url)
            foldedGroup = TabSearch.fold(String(group.prefix(TabSearch.maxTitleLength)))
        }
    }

    /// Longest query read, and most words in it (a paste can't make every
    /// keystroke slow).
    public static let maxQueryLength = 200
    public static let maxWords = 8
    /// Longest title read for matching.
    static let maxTitleLength = 300
    /// Longest address (host + path) read for matching.
    static let maxAddressLength = 300
    /// Most later matches looked at for a word start before settling for "anywhere".
    static let maxWordStartProbes = 32

    /// Lowercased, without accents or width differences ("Café" → "cafe").
    public static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// The words of a query, folded, at most `maxWords`.
    public static func words(_ query: String) -> [String] {
        let q = fold(String(query.prefix(maxQueryLength)))
        return Array(q.split(whereSeparator: { $0.isWhitespace }).prefix(maxWords).map(String.init))
    }

    /// What a tab's address is matched on: host without "www." and the
    /// path. Never the query or fragment (they hold tokens and IDs that
    /// would match noise).
    public static func address(_ url: URL?) -> String {
        guard let url, let host = url.host, !host.isEmpty else { return "" }
        let h = host.lowercased().hasPrefix("www.") ? String(host.dropFirst(4)) : host
        let path = url.path == "/" ? "" : url.path
        // A page sets its own path (pushState): capped like the title, so a
        // huge one can't make every keystroke slow.
        return fold(String((h + path).prefix(maxAddressLength)))
    }

    /// The host shown under a tab's title in the list ("" for a local page).
    public static func shownHost(_ url: URL?) -> String {
        guard let host = url?.host, !host.isEmpty else { return "" }
        let h = host.lowercased()
        return h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
    }

    /// How well one word matches a folded text: 3 at the very start, 2 at
    /// the start of a word, 1 anywhere, nil not at all.
    static func wordScore(_ word: String, in text: String) -> Int? {
        guard !word.isEmpty, let first = text.range(of: word) else { return nil }
        if first.lowerBound == text.startIndex { return 3 }
        var r: Range<String.Index>? = first
        var probes = 0
        while let m = r, probes < maxWordStartProbes {
            probes += 1
            let before = text[text.index(before: m.lowerBound)]
            if !(before.isLetter || before.isNumber) { return 2 }
            r = text.range(of: word, range: text.index(after: m.lowerBound)..<text.endIndex)
        }
        return 1
    }

    /// Score of a tab for the query words (higher is better), nil if any
    /// word matches none of its title, address and group. The title counts
    /// double: it is what the user remembers.
    /// `group`: the tab group's name, matched like the address ("work
    /// notes" finds a "Notes" tab in the Work group).
    public static func score(words: [String], title: String, address: String, group: String = "") -> Int? {
        score(words: words, folded: fold(String(title.prefix(maxTitleLength))), address: address,
              group: fold(String(group.prefix(maxTitleLength))))
    }

    static func score(words: [String], folded t: String, address: String, group: String = "") -> Int? {
        var total = 0
        for w in words {
            let inTitle = wordScore(w, in: t).map { $0 * 2 }
            let inAddress = wordScore(w, in: address)
            let inGroup = group.isEmpty ? nil : wordScore(w, in: group)
            guard let best = [inTitle, inAddress, inGroup].compactMap({ $0 }).max() else { return nil }
            total += best
        }
        return total
    }

    /// The items matching `query`, best first, then most recently used. An
    /// empty query lists them all by recency. At most `limit`.
    public static func rank<ID>(_ items: [Item<ID>], query: String, limit: Int = 200) -> [Item<ID>] {
        let ws = words(query)
        var scored: [(Item<ID>, Int)] = []
        scored.reserveCapacity(items.count)
        for item in items {
            if ws.isEmpty { scored.append((item, 0)); continue }
            if let s = score(words: ws, folded: item.foldedTitle, address: item.foldedAddress, group: item.foldedGroup) {
                scored.append((item, s))
            }
        }
        scored.sort { a, b in a.1 != b.1 ? a.1 > b.1 : a.0.lastActive > b.0.lastActive }
        return scored.prefix(max(0, limit)).map(\.0)
    }

    /// Ranked `ids` with only the best of each group kept, in order, at most
    /// `limit` (a closed window's tabs give one row, for the window, at the
    /// place of its best-matching tab). `group` nil: the id stands alone.
    public static func firstPerGroup<ID, G: Hashable>(_ ids: [ID], group: (ID) -> G?, limit: Int) -> [ID] {
        var seen = Set<G>()
        var out: [ID] = []
        for id in ids {
            guard out.count < limit else { break }
            if let g = group(id) { guard seen.insert(g).inserted else { continue } }
            out.append(id)
        }
        return out
    }

    /// Address bar "Switch to Tab" rows: the open tabs (never the one the
    /// bar belongs to) best matching what was typed, at most `limit`, and
    /// only once `minLength` characters are typed (one letter matches nearly
    /// every tab). An address typed in full ("https://…") is matched on its
    /// host and path, as tabs are.
    public static let switchMinLength = 2
    public static func switchCandidates<ID>(_ items: [Item<ID>], typed: String, excluding current: ID?, limit: Int = 2) -> [Item<ID>] {
        var q = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count >= switchMinLength else { return [] }
        if let u = URL(string: q), u.scheme == "http" || u.scheme == "https", u.host != nil { q = address(u) }
        else if q.lowercased().hasPrefix("www.") { q = String(q.dropFirst(4)) }
        return rank(items.filter { $0.id != current }, query: q, limit: limit)
    }

    /// Same page as an open tab (the whole address but the #fragment; a
    /// different query is a different page, as `watch?v=1` and `?v=2`): its
    /// history row is dropped in favour of "Switch to Tab".
    public static func samePage(_ a: URL?, _ b: URL?) -> Bool {
        func key(_ u: URL?) -> String? {
            guard let u, var c = URLComponents(url: u, resolvingAgainstBaseURL: false), c.host != nil else { return nil }
            c.fragment = nil
            c.scheme = c.scheme?.lowercased()
            c.host = c.host?.lowercased()
            if c.path.isEmpty { c.path = "/" }
            return c.string
        }
        guard let ka = key(a) else { return false }
        return ka == key(b)
    }

    /// A row's note for its tab group: "Group Work", or "Blue group" for
    /// one without a name; "Group Work, collapsed" when its tabs are
    /// hidden (the row still finds and opens it). "" for no group. Without
    /// `collapsed`, also the text a tab's group is matched on, so the
    /// search finds what the row says.
    public static func groupDetail(name: String, color: String, collapsed: Bool = false) -> String {
        guard !color.isEmpty || !name.isEmpty else { return "" }
        let base = name.isEmpty ? "\(color) group" : "Group \(name)"
        return collapsed ? "\(base), collapsed" : base
    }

    /// Which windows' tabs a window's search lists. A normal window lists every
    /// normal window. A private window lists only its own tabs, because each private
    /// window has its own store. A normal window never lists a private one.
    public static func scope<W>(from window: W, isPrivate: (W) -> Bool, all: [W], same: (W, W) -> Bool) -> [W] {
        if isPrivate(window) { return [window] }
        var out = all.filter { !isPrivate($0) }
        if !out.contains(where: { same($0, window) }) { out.insert(window, at: 0) }
        return out
    }

    /// The row to highlight after the list is rebuilt while it is up (a tab closed
    /// from it or by its page, a title changed). `rows` holds each row's id, nil for
    /// headers. The highlight stays on the same item if it is still listed. If it
    /// isn't, it goes to the first pickable row at or after `index` (the one that took
    /// its place), else the last pickable row. nil when nothing was highlighted
    /// (`index` < 0) or nothing is pickable.
    public static func reselect<ID: Hashable>(previous: ID?, at index: Int, in rows: [ID?]) -> Int? {
        if let previous, let i = rows.firstIndex(where: { $0 == previous }) { return i }
        guard index >= 0 else { return nil }
        let pickable = rows.indices.filter { rows[$0] != nil }
        return pickable.first { $0 >= index } ?? pickable.last
    }

    /// What VoiceOver says once typing pauses, as the list's headers show
    /// it: "3 open tabs, 1 recently closed", "1 open tab", "2 recently
    /// closed", "No tabs match". `capped`: the open list stopped at its
    /// limit ("200 or more open tabs"). Nothing for an empty query (the
    /// whole list is back, which needs no count read out).
    public static func announcement(open: Int, closed: Int, capped: Bool = false, query: String) -> String? {
        guard !words(query).isEmpty else { return nil }
        var parts: [String] = []
        if open > 0 { parts.append(capped ? "\(open) or more open tabs" : open == 1 ? "1 open tab" : "\(open) open tabs") }
        if closed > 0 { parts.append("\(closed) recently closed") }
        return parts.isEmpty ? "No tabs match" : parts.joined(separator: ", ")
    }
}
