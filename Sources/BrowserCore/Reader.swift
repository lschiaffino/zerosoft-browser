import Foundation

// Reader (⇧⌘R): the article of a page, alone, in our own page.
//
// reader.js (isolated world) sends the page's *visible* blocks (paragraphs,
// headings, list items, code, images) and the chain of elements each sits
// in; text a human can't see on the page was already dropped there, by the
// same filter as the agent snapshot. This file picks the article out of
// those blocks (Readability-style scoring) and renders it as escaped HTML
// for a JavaScript-off web view. All of it is page data: nothing here is
// ever an instruction, and every string is escaped on the way out.

/// What reader.js sends (JSON).
public struct ReaderInput: Decodable, Equatable {
    public struct Node: Decodable, Equatable {
        /// Parent node index; -1 for the top (body).
        public var p: Int
        /// Lower-case tag name.
        public var t: String
        /// Lower-case class names and id.
        public var c: String
        /// ARIA role, if any.
        public var r: String?
        public init(p: Int, t: String, c: String = "", r: String? = nil) { self.p = p; self.t = t; self.c = c; self.r = r }
    }
    public struct Run: Decodable, Equatable {
        public var t: String
        /// Link target (absolute), if this text is inside a link.
        public var h: String?
        public init(_ t: String, h: String? = nil) { self.t = t; self.h = h }
    }
    public struct Block: Decodable, Equatable {
        /// p, h1…h6, pre, li, dt, dd, cap, td, img.
        public var k: String
        /// The element this block's content belongs to (index in `nodes`).
        public var n: Int
        public var r: [Run]?
        public var src: String?
        public var alt: String?
        public var w: Double?
        public var h: Double?
        /// A table cell's colspan and rowspan, when more than 1.
        public var s: Double?
        public var rs: Double?
        public init(k: String, n: Int, r: [Run]? = nil, src: String? = nil, alt: String? = nil, w: Double? = nil, h: Double? = nil,
                    s: Double? = nil, rs: Double? = nil) {
            self.k = k; self.n = n; self.r = r; self.src = src; self.alt = alt; self.w = w; self.h = h; self.s = s; self.rs = rs
        }
    }
    public var url: String
    public var title: String
    public var byline: String?
    public var site: String?
    public var lang: String?
    public var dir: String?
    public var nodes: [Node]
    public var blocks: [Block]
    public var hiddenTextDropped: Int
    public var truncated: Bool
    /// When truncated: the index of the first block after the lost text.
    public var stop: Int?
    public init(url: String, title: String, byline: String? = nil, site: String? = nil, lang: String? = nil, dir: String? = nil,
                nodes: [Node], blocks: [Block], hiddenTextDropped: Int = 0, truncated: Bool = false, stop: Int? = nil) {
        self.url = url; self.title = title; self.byline = byline; self.site = site; self.lang = lang; self.dir = dir
        self.nodes = nodes; self.blocks = blocks; self.hiddenTextDropped = hiddenTextDropped; self.truncated = truncated
        self.stop = stop
    }
}

public struct ReaderArticle: Equatable {
    public struct Run: Equatable {
        public var text: String
        public var link: URL?
        public init(_ text: String, link: URL? = nil) { self.text = text; self.link = link }
    }
    public enum Item: Equatable {
        case heading(level: Int, [Run])
        case paragraph([Run])
        case quote([Run])
        case code(String)
        case list(ordered: Bool, [[Run]])
        case image(URL, alt: String)
        case caption([Run])
        /// A data table: rows of cells; a row of header cells (`th`) is a header row.
        case table([TableRow])
    }
    public struct TableRow: Equatable {
        public var cells: [[Run]]
        public var header: Bool
        /// Each cell's colspan (1 for most).
        public var spans: [Int]
        public init(_ cells: [[Run]], header: Bool = false, spans: [Int]? = nil) {
            self.cells = cells; self.header = header; self.spans = spans ?? cells.map { _ in 1 }
        }
        /// Columns the row covers.
        public var width: Int { spans.reduce(0, +) }
    }
    /// A table is kept as a table only when it reads like data (otherwise
    /// its cells are paragraphs, as before): at least 2 rows and 2 columns,
    /// every row as wide as the others, counting colspans (a hidden cell
    /// would put values under the wrong header; an empty visible cell is
    /// sent, so it doesn't), no rowspan, some text, short cells, not mostly
    /// links, and not huge.
    public static let tableMaxRows = 500
    public static let tableMaxColumns = 30
    public static let tableMaxAverageCell = 200
    /// One cell longer than this holds text, not data (a layout table).
    public static let tableMaxCell = 500
    public var title: String
    public var byline: String?
    public var site: String?
    public var lang: String?
    public var rtl: Bool
    /// The page itself is http: its http images may load too. On an https
    /// page only https images do (no cleartext request the page didn't make).
    public var httpImages = false
    public var items: [Item]
    /// reader.js lost text (its block, character, depth, node or time limit)
    /// where the article was still going: Reader says it may not show
    /// everything. Text lost only in comments or lists after the article
    /// doesn't count.
    public var truncated = false
    public var words: Int
    /// Minutes at 230 words a minute, at least 1.
    public var minutes: Int { max(1, Int((Double(words) / 230).rounded())) }
}

public enum ReaderExtractor {
    /// Largest reader.js answer read (bytes); a page past it doesn't open in Reader.
    public static let maximumInputBytes = 4 * 1024 * 1024
    /// Least article text (characters) for a page to open in Reader.
    public static let minimumChars = 250

    static let positive = try! NSRegularExpression(pattern: "article|body|content|entry|hentry|h-entry|main|page|pagination|post|text|blog|story")
    static let negative = try! NSRegularExpression(pattern: "-ad-|hidden|^hid$| hid$| hid |^hid |banner|combx|comment|com-|contact|footer|gdpr|masthead|media|meta|outbrain|promo|related|scroll|share|shoutbox|sidebar|skyscraper|sponsor|shopping|tags|widget")
    /// Readability's "unlikely candidates", plus newsletter/cookie/consent boxes.
    static let unlikely = try! NSRegularExpression(pattern: "-ad-|ai2html|banner|breadcrumbs|combx|comment|community|cover-wrap|disqus|extra|footer|gdpr|header|legends|menu|related|remark|replies|rss|shoutbox|sidebar|skyscraper|social|sponsor|supplemental|ad-break|agegate|pagination|pager|popup|yom-remote|newsletter|subscribe|cookie|consent|share|promo")
    static let maybe = try! NSRegularExpression(pattern: "and|article|body|column|content|main|shadow")
    /// The article's own "By … · date" line: shown once, in Reader's header.
    static let bylineClass = try! NSRegularExpression(pattern: "byline|author|dateline|writtenby|(^| )meta( |$)")
    static let junkTags: Set<String> = ["nav", "aside", "footer", "form", "menu", "dialog"]
    static let junkRoles: Set<String> = ["navigation", "complementary", "contentinfo", "dialog", "alertdialog", "banner", "menu", "menubar", "search", "toolbar"]

    static func matches(_ re: NSRegularExpression, _ s: String) -> Bool {
        re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }

    static func text(_ runs: [ReaderInput.Run]?) -> String {
        (runs ?? []).map(\.t).joined()
    }
    static func trimmed(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// A node that never holds article content (nav, sidebars, comments…).
    static func isJunk(_ n: ReaderInput.Node) -> Bool {
        if junkTags.contains(n.t) { return true }
        if let r = n.r, junkRoles.contains(r) { return true }
        return !n.c.isEmpty && matches(unlikely, n.c) && !matches(maybe, n.c) && n.t != "body" && n.t != "article" && n.t != "main"
    }

    static func classWeight(_ n: ReaderInput.Node) -> Double {
        guard !n.c.isEmpty else { return 0 }
        var w = 0.0
        if matches(negative, n.c) { w -= 25 }
        if matches(positive, n.c) { w += 25 }
        return w
    }

    static func tagWeight(_ t: String) -> Double {
        switch t {
        case "article", "main": return 10
        case "div": return 5
        case "pre", "td", "blockquote": return 3
        case "address", "ol", "ul", "dl", "dd", "dt", "li", "form": return -3
        case "h1", "h2", "h3", "h4", "h5", "h6", "th": return -5
        default: return 0
        }
    }

    /// The article, or nil when the page doesn't read like one.
    public static func article(from input: ReaderInput) -> ReaderArticle? {
        let nodes = input.nodes
        let valid = { (i: Int) in i >= 0 && i < nodes.count }
        // Ancestor chains (self first), cycle- and depth-safe.
        func chain(_ start: Int) -> [Int] {
            var out: [Int] = []
            var i = start
            while valid(i), out.count < 400 { out.append(i); let p = nodes[i].p; if p >= i { break }; i = p }
            return out
        }
        let blocks = input.blocks.filter { valid($0.n) }
        // Characters and link characters under each node.
        var chars = [Double](repeating: 0, count: nodes.count)
        var linkChars = [Double](repeating: 0, count: nodes.count)
        var blockText: [String] = []
        for b in blocks {
            let t = trimmed(text(b.r))
            blockText.append(t)
            let c = Double(t.count)
            let l = Double((b.r ?? []).filter { $0.h != nil }.map { trimmed($0.t).count }.reduce(0, +))
            for a in chain(b.n) { chars[a] += c; linkChars[a] += l }
        }
        func density(_ i: Int) -> Double { chars[i] > 0 ? min(1, linkChars[i] / chars[i]) : 0 }

        // Score paragraphs into their ancestors.
        var score: [Int: Double] = [:]
        for (b, t) in zip(blocks, blockText) where ["p", "pre", "td"].contains(b.k) && t.count >= 25 {
            let commas = t.filter { $0 == "," || $0 == "，" || $0 == "、" }.count
            let s = 1 + Double(commas) + min(Double(t.count / 100), 3)
            // The block's own element is the paragraph; its ancestors get the score.
            for (level, a) in chain(b.n).dropFirst().prefix(5).enumerated() {
                if score[a] == nil { score[a] = tagWeight(nodes[a].t) + classWeight(nodes[a]) }
                let divider = level == 0 ? 1.0 : level == 1 ? 2.0 : Double(level) * 3
                score[a]! += s / divider
            }
        }
        var final: [Int: Double] = [:]
        for (i, s) in score where !isJunk(nodes[i]) { final[i] = s * (1 - density(i)) }
        guard let top = final.max(by: { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) }) else { return nil }

        // The top element plus its siblings that also hold article text.
        var roots: Set<Int> = [top.key]
        let parent = nodes[top.key].p
        if valid(parent) {
            let threshold = max(10, top.value * 0.2)
            for (i, n) in nodes.enumerated() where n.p == parent && i != top.key && !isJunk(n) {
                var s = final[i] ?? -.infinity
                if !n.c.isEmpty, n.c == nodes[top.key].c { s += top.value * 0.2 }
                if s >= threshold { roots.insert(i); continue }
                if n.t == "p" {
                    let len = chars[i], ld = density(i)
                    if len > 80 && ld < 0.25 { roots.insert(i) }
                    else if len > 0 && len <= 80 && ld == 0 {
                        let body = blocks.indices.filter { blocks[$0].n == i }.map { blockText[$0] }.joined()
                        if body.hasSuffix(".") || body.hasSuffix("。") { roots.insert(i) }
                    }
                }
            }
        }

        // Blocks under a root, minus nav/sidebars/comments inside it and link lists.
        var kept: [(ReaderInput.Block, String, [Int])] = []
        var keptAt: [Int] = [] // each kept block's index in `blocks`
        var foundByline: String?
        for (bi, (b, t)) in zip(blocks, blockText).enumerated() {
            let c = chain(b.n)
            guard let r = c.firstIndex(where: { roots.contains($0) }) else { continue }
            if c[..<r].contains(where: { isJunk(nodes[$0]) }) { continue }
            if b.k == "p", t.count < 100, c.prefix(2).contains(where: { matches(bylineClass, nodes[$0].c) }) {
                if foundByline == nil { foundByline = t }
                continue
            }
            kept.append((b, t, c))
            keptAt.append(bi)
        }

        let pageURL = URL(string: input.url)
        func runs(_ b: ReaderInput.Block, pre: Bool = false) -> [ReaderArticle.Run] {
            var out: [ReaderArticle.Run] = []
            for r in b.r ?? [] {
                var link = r.h.flatMap(URL.init(string:))
                if let l = link, !["http", "https"].contains(l.scheme?.lowercased() ?? "") { link = nil }
                if let l = link, let pageURL, sameDocument(l, pageURL) { link = nil }
                let t = pre ? r.t : r.t.replacingOccurrences(of: "[ \\t\\r\\f]+", with: " ", options: .regularExpression)
                if let last = out.last, last.link == link { out[out.count - 1].text += t } else if !t.isEmpty { out.append(.init(t, link: link)) }
            }
            // Trim the ends of the block.
            if !pre, !out.isEmpty {
                out[0].text = String(out[0].text.drop(while: { $0.isWhitespace }))
                let n = out.count - 1
                while let l = out[n].text.last, l.isWhitespace { out[n].text.removeLast() }
                out.removeAll { $0.text.isEmpty }
            }
            return out
        }
        func linkShare(_ b: ReaderInput.Block, _ t: String) -> Double {
            guard !t.isEmpty else { return 0 }
            return Double((b.r ?? []).filter { $0.h != nil }.map { trimmed($0.t).count }.reduce(0, +)) / Double(t.count)
        }

        var items: [ReaderArticle.Item] = []
        var wordCount = 0
        var images: Set<URL> = []
        let httpPage = pageURL?.scheme?.lowercased() == "http"
        let imageSchemes: Set<String> = httpPage ? ["http", "https"] : ["https"]
        // Consecutive cells of one table from `start`: the index after them,
        // and the table item with its words, or nil when it doesn't read
        // like data (its cells are then paragraphs, all of them).
        func tableOf(_ c: [Int]) -> Int? { c.first { nodes[$0].t == "table" } }
        func table(at start: Int) -> (end: Int, table: (ReaderArticle.Item, Int)?) {
            guard let tb = tableOf(kept[start].2) else { return (start + 1, nil) }
            var rows: [ReaderArticle.TableRow] = []
            var rowNode: Int?
            var j = start, chars = 0, cells = 0, linked = 0.0, longest = 0, cellChars = 0
            var spanned = false, rowSpans = false
            while j < kept.count, kept[j].0.k == "td", tableOf(kept[j].2) == tb {
                let (cb, ct, _) = kept[j]
                let tr = nodes[cb.n].p
                if rows.isEmpty || tr != rowNode { rows.append(.init([], header: true)); rowNode = tr }
                let r = rows.count - 1
                if j > start, kept[j - 1].0.n == cb.n, !rows[r].cells.isEmpty {
                    // The same cell split around a block child (<hr>, a hidden <div>): one cell.
                    rows[r].cells[rows[r].cells.count - 1] += [.init(" ")] + runs(cb)
                    cellChars += ct.count
                } else {
                    rows[r].cells.append(runs(cb))
                    // A colspan from the page: a whole number from 2 to the column limit, else not a data table.
                    var span = 1
                    if let s = cb.s {
                        if s >= 2, s <= Double(ReaderArticle.tableMaxColumns), s == s.rounded() { span = Int(s) } else { spanned = true }
                    }
                    if let rs = cb.rs, rs != 1 { rowSpans = true }
                    rows[r].spans.append(span)
                    cells += 1; cellChars = ct.count
                }
                // An empty corner cell (often a <td>) doesn't make the first row a body
                // row. Further down, a label with blank values is still a body row.
                if nodes[cb.n].t != "th", !(ct.isEmpty && r == 0) { rows[r].header = false }
                longest = max(longest, cellChars)
                chars += ct.count; linked += linkShare(cb, ct) * Double(ct.count)
                j += 1
            }
            let columns = rows.map(\.width).max() ?? 0
            guard !spanned, !rowSpans, chars > 0,
                  rows.count >= 2, rows.count <= ReaderArticle.tableMaxRows, columns >= 2, columns <= ReaderArticle.tableMaxColumns,
                  rows.allSatisfy({ $0.width == columns }), longest <= ReaderArticle.tableMaxCell,
                  chars / max(cells, 1) <= ReaderArticle.tableMaxAverageCell, linked / Double(chars) <= 0.5 else { return (j, nil) }
            // A row of empty cells only is no header.
            for k in rows.indices where rows[k].cells.allSatisfy(\.isEmpty) { rows[k].header = false }
            let words = rows.flatMap(\.cells).map { Self.words(in: $0.map(\.text).joined()) }.reduce(0, +)
            return (j, (.table(rows), words))
        }
        var plainCellsUntil = 0

        var i = 0
        while i < kept.count {
            let (b, t, c) = kept[i]
            if b.k == "td", i >= plainCellsUntil {
                let (end, found) = table(at: i)
                if let (item, words) = found {
                    items.append(item); wordCount += words; i = end
                    continue
                }
                plainCellsUntil = end
            }
            switch b.k {
            case "img":
                if let s = b.src, let u = URL(string: s), imageSchemes.contains(u.scheme?.lowercased() ?? ""),
                   (b.w ?? 999) >= 100, (b.h ?? 999) >= 60, images.insert(u).inserted {
                    items.append(.image(u, alt: trimmed(b.alt ?? "")))
                }
                i += 1
            case "li":
                // Consecutive items of one list are one list; a list of links (related, tags) goes.
                let list = b.n < nodes.count ? nodes[b.n].p : -1
                var j = i
                var entries: [[ReaderArticle.Run]] = []
                var total = 0.0, linked = 0.0
                while j < kept.count, kept[j].0.k == "li", valid(kept[j].0.n), nodes[kept[j].0.n].p == list {
                    let r = runs(kept[j].0)
                    if !r.isEmpty { entries.append(r) }
                    total += Double(kept[j].1.count); linked += linkShare(kept[j].0, kept[j].1) * Double(kept[j].1.count)
                    j += 1
                }
                if j == i { j = i + 1; entries = [runs(b)].filter { !$0.isEmpty } ; total = Double(t.count); linked = linkShare(b, t) * total }
                if !entries.isEmpty, total == 0 || linked / total <= 0.5 {
                    items.append(.list(ordered: valid(list) && nodes[list].t == "ol", entries))
                    wordCount += entries.map { Self.words(in: $0.map(\.text).joined()) }.reduce(0, +)
                }
                i = j
            case "pre":
                let code = text(b.r)
                if !trimmed(code).isEmpty { items.append(.code(code)); wordCount += Self.words(in: code) }
                i += 1
            default:
                i += 1
                if t.isEmpty { continue }
                let share = linkShare(b, t)
                let r = runs(b)
                guard !r.isEmpty else { continue }
                if b.k.count == 2, b.k.hasPrefix("h"), let level = Int(b.k.dropFirst()), (1...6).contains(level) {
                    if share > 0.5 { continue }
                    items.append(.heading(level: level, r))
                } else if b.k == "cap" {
                    items.append(.caption(r))
                } else {
                    // A short line that is all link ("Read more", "Share") isn't text.
                    if share > 0.5 && t.count < 300 { continue }
                    let quoted = c.contains { nodes[$0].t == "blockquote" }
                    items.append(quoted ? .quote(r) : .paragraph(r))
                }
                wordCount += Self.words(in: t)
            }
        }

        let textChars = kept.filter { ["p", "pre", "td", "li", "dd"].contains($0.0.k) }.map(\.1.count).reduce(0, +)
        guard textChars >= minimumChars else { return nil }

        // Title: the page's h1 when document.title contains it ("Title | Site").
        let docTitle = trimmed(input.title)
        var title = cleanTitle(docTitle)
        for (b, t) in zip(blocks, blockText) where b.k == "h1" && t.count >= 10 {
            if docTitle.localizedCaseInsensitiveContains(t) || docTitle.isEmpty { title = t; break }
        }
        // The same heading again at the top of the text.
        if let k = items.prefix(3).firstIndex(where: {
            if case .heading(_, let r) = $0 { return trimmed(r.map(\.text).joined()).caseInsensitiveCompare(title) == .orderedSame }
            return false
        }) { items.remove(at: k) }
        if title.isEmpty { title = pageURL?.host ?? "" }

        let lang = input.lang.flatMap { $0.range(of: "^[A-Za-z]{1,8}(-[A-Za-z0-9]{1,8})*$", options: .regularExpression) != nil ? $0 : nil }
        // The byline as the page shows it; never a <meta> the user didn't see.
        let byline = foundByline.map(trimmed).flatMap { $0.isEmpty || $0.hasPrefix("http") ? nil : String($0.prefix(200)) }
        // The site, from the browser (the address, as the address bar shows it), not from the page.
        let site = pageURL?.host.map(HostDisplay.displayHost).flatMap { $0.isEmpty ? nil : $0 }
        return ReaderArticle(title: String(title.prefix(300)), byline: byline, site: site, lang: lang,
                             rtl: input.dir?.lowercased() == "rtl", httpImages: httpPage, items: items,
                             truncated: Self.articleCut(input, keptAt: keptAt, blockCount: blocks.count), words: wordCount)
    }

    /// Within this many blocks of the stop point, the article counts as cut there
    /// (a share bar or byline line may sit between its last paragraph and the cut).
    static let cutSlack = 3

    /// Whether the text reader.js lost was in the article: the article starts
    /// at or before the stop point and still runs within `cutSlack` blocks of it.
    /// Without a stop point (an older answer), the flag stands.
    static func articleCut(_ input: ReaderInput, keptAt: [Int], blockCount: Int) -> Bool {
        guard input.truncated else { return false }
        guard let stop = input.stop.map({ min(max($0, 0), blockCount) }) else { return true }
        guard let first = keptAt.first, let last = keptAt.last else { return false }
        return first <= stop && last >= stop - 1 - cutSlack
    }

    static func words(in s: String) -> Int {
        s.split(whereSeparator: { $0.isWhitespace }).count
    }

    /// Reader opened on `opened` still describes the page at `now`: the same
    /// address but for the #fragment (an in-page jump). A site's own
    /// history.pushState to another path or query is another article.
    public static func stillShows(opened: URL?, now: URL?) -> Bool {
        guard let opened, let now else { return false }
        return sameDocument(opened, now)
    }

    static func sameDocument(_ a: URL, _ b: URL) -> Bool {
        var x = URLComponents(url: a, resolvingAgainstBaseURL: false), y = URLComponents(url: b, resolvingAgainstBaseURL: false)
        x?.fragment = nil; y?.fragment = nil
        return x != nil && x?.url == y?.url
    }

    /// "Title | Site" → "Title" when what's left still reads as a title.
    static func cleanTitle(_ t: String) -> String {
        for sep in [" | ", " – ", " — ", " - ", " · ", " :: "] {
            if let r = t.range(of: sep, options: .backwards) {
                let head = String(t[..<r.lowerBound])
                if Self.words(in: head) >= 3 { return trimmed(head) }
            }
        }
        return t
    }
}

/// How Reader looks (the "Aa" menu): a theme and a font, kept as a
/// setting for every article, as in Safari. Applied as two attributes on the
/// reader page's root element; the CSS is ours, with system fonts only.
public struct ReaderAppearance: Equatable, Sendable {
    public enum Theme: String, CaseIterable, Sendable {
        case automatic, light, sepia, dark
        public var title: String {
            switch self {
            case .automatic: return "Automatic"
            case .light: return "Light"
            case .sepia: return "Sepia"
            case .dark: return "Dark"
            }
        }
    }

    public enum Font: String, CaseIterable, Sendable {
        case serif, sans
        public var title: String { self == .serif ? "Serif" : "Sans-serif" }
    }

    public var theme: Theme
    public var font: Font

    public init(theme: Theme = .automatic, font: Font = .serif) {
        self.theme = theme
        self.font = font
    }

    public static let `default` = ReaderAppearance()

    /// Stored values (`defaults write` may put anything there): unknown ones
    /// read as the default.
    public init(theme rawTheme: String?, font rawFont: String?) {
        self.init(theme: rawTheme.flatMap(Theme.init(rawValue:)) ?? .automatic,
                  font: rawFont.flatMap(Font.init(rawValue:)) ?? .serif)
    }
}

public enum ReaderHTML {
    /// JavaScript is off in the reader view too; this CSP is a second wall:
    /// no scripts, frames, fonts, fetches or forms — images and our style only.
    public static func csp(httpImages: Bool) -> String {
        "default-src 'none'; img-src https:\(httpImages ? " http:" : ""); style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'"
    }

    public static func escape(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.count)
        for ch in s.unicodeScalars {
            switch ch {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&#39;"
            case "\u{0}": continue
            default: out.unicodeScalars.append(ch)
            }
        }
        return out
    }

    static func inline(_ runs: [ReaderArticle.Run]) -> String {
        runs.map { r in
            let t = escape(r.text).replacingOccurrences(of: "\n", with: "<br>")
            guard let l = r.link else { return t }
            return "<a href=\"\(escape(l.absoluteString))\">\(t)</a>"
        }.joined()
    }

    /// The same reader page in another appearance: only the root's two
    /// attributes change. Article text escapes `"`, so the first
    /// `data-theme="…" data-font="…"` is always the root's.
    public static func restyled(_ html: String, _ a: ReaderAppearance) -> String {
        guard let r = html.range(of: #"data-theme="[a-z]+" data-font="[a-z]+""#, options: .regularExpression) else { return html }
        return html.replacingCharacters(in: r, with: "data-theme=\"\(a.theme.rawValue)\" data-font=\"\(a.font.rawValue)\"")
    }

    public static func render(_ a: ReaderArticle, appearance: ReaderAppearance = .default) -> String {
        var body = ""
        for item in a.items {
            switch item {
            case .heading(let level, let r):
                // h1 is the article's title: the text's own headings start at h2.
                let l = min(6, max(2, level))
                body += "<h\(l)>\(inline(r))</h\(l)>\n"
            case .paragraph(let r): body += "<p>\(inline(r))</p>\n"
            case .quote(let r): body += "<blockquote><p>\(inline(r))</p></blockquote>\n"
            case .code(let s): body += "<pre><code>\(escape(s))</code></pre>\n"
            case .list(let ordered, let entries):
                let tag = ordered ? "ol" : "ul"
                body += "<\(tag)>" + entries.map { "<li>\(inline($0))</li>" }.joined() + "</\(tag)>\n"
            case .image(let u, let alt):
                body += "<figure><img src=\"\(escape(u.absoluteString))\" alt=\"\(escape(alt))\" loading=\"lazy\" referrerpolicy=\"no-referrer\"></figure>\n"
            case .caption(let r): body += "<p class=\"caption\">\(inline(r))</p>\n"
            case .table(let rows):
                body += "<div class=\"table\"><table>"
                for row in rows {
                    let tag = row.header ? "th" : "td"
                    body += "<tr>" + zip(row.cells, row.spans).map { cell, span in
                        // A number we checked, never page text.
                        let colspan = span > 1 ? " colspan=\"\(span)\"" : ""
                        return "<\(tag)\(colspan)>\(inline(cell))</\(tag)>"
                    }.joined() + "</tr>"
                }
                body += "</table></div>\n"
            }
        }
        var meta: [String] = []
        if let b = a.byline { meta.append(escape(b)) }
        meta.append("\(a.minutes) min read")
        let site = a.site.map { "<p class=\"site\">\(escape($0))</p>" } ?? ""
        let lang = a.lang.map { " lang=\"\(escape($0))\"" } ?? ""
        // Our words, never the page's: a long page may go past what Reader reads
        // (in English and left to right, whatever the article's language).
        if a.truncated {
            body += "<p class=\"truncated\" role=\"note\" lang=\"en\" dir=\"ltr\">Reader may not show all of this page. Press ⇧⌘R to see it whole.</p>\n"
        }
        return """
        <!doctype html>
        <html\(lang) dir="\(a.rtl ? "rtl" : "auto")" data-theme="\(appearance.theme.rawValue)" data-font="\(appearance.font.rawValue)"><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="\(csp(httpImages: a.httpImages))">
        <meta name="referrer" content="no-referrer">
        <meta name="color-scheme" content="light dark">
        <title>\(escape(a.title))</title>
        <style>\(style)</style></head>
        <body><article>
        <header>\(site)<h1>\(escape(a.title))</h1><p class="byline">\(meta.joined(separator: " · "))</p></header>
        \(body)</article></body></html>
        """
    }

    static let style = """
    :root { color-scheme: light dark; --bg: #fbfbfa; --fg: #1d1d1f; --muted: #6e6e73; --link: #0a64d6; --rule: rgba(0,0,0,.1); --code: rgba(0,0,0,.05); }
    @media (prefers-color-scheme: dark) { :root { --bg: #1f1f21; --fg: #e6e6e9; --muted: #98989d; --link: #6cb0ff; --rule: rgba(255,255,255,.14); --code: rgba(255,255,255,.07); } }
    :root[data-theme=light] { color-scheme: light; --bg: #fbfbfa; --fg: #1d1d1f; --muted: #6e6e73; --link: #0a64d6; --rule: rgba(0,0,0,.1); --code: rgba(0,0,0,.05); }
    :root[data-theme=sepia] { color-scheme: light; --bg: #f6efe1; --fg: #4a3523; --muted: #86705b; --link: #96520f; --rule: rgba(74,53,35,.16); --code: rgba(74,53,35,.07); }
    :root[data-theme=dark] { color-scheme: dark; --bg: #1f1f21; --fg: #e6e6e9; --muted: #98989d; --link: #6cb0ff; --rule: rgba(255,255,255,.14); --code: rgba(255,255,255,.07); }
    html { background: var(--bg); }
    body { margin: 0; color: var(--fg); font: 20px/1.6 ui-serif, "New York", Georgia, serif; -webkit-font-smoothing: antialiased; overflow-wrap: break-word; }
    article { max-width: 680px; margin: 0 auto; padding: 56px 32px 120px; }
    header { margin-bottom: 32px; padding-bottom: 20px; border-bottom: 1px solid var(--rule); }
    h1 { font: 700 34px/1.2 -apple-system, system-ui, sans-serif; margin: 0 0 12px; letter-spacing: -0.01em; }
    h2, h3, h4, h5, h6 { font-family: -apple-system, system-ui, sans-serif; line-height: 1.3; margin: 1.6em 0 .5em; }
    h2 { font-size: 26px; } h3 { font-size: 22px; } h4, h5, h6 { font-size: 19px; }
    .site, .byline, .caption { font: 15px/1.4 -apple-system, system-ui, sans-serif; color: var(--muted); margin: 0 0 6px; }
    .caption { margin: -12px 0 24px; text-align: center; }
    .truncated { font: 15px/1.4 -apple-system, system-ui, sans-serif; color: var(--muted); border-top: 1px solid var(--rule); padding-top: 12px; margin-top: 32px; }
    p, ul, ol, blockquote, pre, figure { margin: 0 0 1em; }
    a { color: var(--link); text-decoration: none; } a:hover { text-decoration: underline; }
    blockquote { border-inline-start: 3px solid var(--rule); padding-inline-start: 18px; color: var(--muted); font-style: italic; }
    pre { background: var(--code); padding: 14px 16px; border-radius: 8px; overflow-x: auto; font: 15px/1.5 ui-monospace, Menlo, monospace; }
    figure { text-align: center; } img { max-width: 100%; height: auto; border-radius: 4px; }
    .table { overflow-x: auto; margin: 0 0 1.2em; }
    table { border-collapse: collapse; font: 16px/1.45 -apple-system, system-ui, sans-serif; min-width: 60%; }
    th, td { text-align: start; vertical-align: top; padding: 6px 14px 6px 0; border-bottom: 1px solid var(--rule); }
    th { font-weight: 600; color: var(--muted); }
    :root[data-font=sans] body { font-family: -apple-system, system-ui, sans-serif; font-size: 19px; }
    """
}
