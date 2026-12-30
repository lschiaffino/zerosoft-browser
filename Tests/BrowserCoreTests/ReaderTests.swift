import Testing
import Foundation
@testable import BrowserCore

/// Builds reader.js-shaped input: a body with nav, an article, a sidebar
/// and comments, each holding blocks.
private struct PageBuilder {
    var nodes: [ReaderInput.Node] = [.init(p: -1, t: "body")]
    var blocks: [ReaderInput.Block] = []

    mutating func node(_ tag: String, in parent: Int, c: String = "", role: String? = nil) -> Int {
        nodes.append(.init(p: parent, t: tag, c: c, r: role)); return nodes.count - 1
    }
    mutating func block(_ k: String, in parent: Int, _ runs: [ReaderInput.Run], tag: String? = nil) {
        let n = node(tag ?? (k == "cap" ? "figcaption" : k), in: parent)
        blocks.append(.init(k: k, n: n, r: runs))
    }
    mutating func p(_ text: String, in parent: Int) { block("p", in: parent, [.init(text)]) }
    mutating func image(_ src: String, in parent: Int, w: Double = 600, h: Double = 400) {
        let n = node("img", in: parent)
        blocks.append(.init(k: "img", n: n, src: src, alt: "A <b>photo</b>", w: w, h: h))
    }
    func input(title: String = "How tides work | Ocean Daily", url: String = "https://news.example/tides") -> ReaderInput {
        ReaderInput(url: url, title: title, byline: "Ana Pérez", site: "Ocean Daily", lang: "en", nodes: nodes, blocks: blocks)
    }
}

private let para = "The moon pulls on the oceans, and the water on the near side bulges toward it, while the far side bulges away; the earth turns under both bulges, so most coasts see two high tides a day."

private func standardPage() -> PageBuilder {
    var b = PageBuilder()
    let nav = b.node("nav", in: 0)
    let ul = b.node("ul", in: nav)
    for t in ["Home", "World", "Science"] { b.block("li", in: ul, [.init(t, h: "https://news.example/\(t.lowercased())")]) }
    let article = b.node("article", in: 0, c: "post-content")
    b.block("h1", in: article, [.init("How tides work")])
    for i in 0..<5 { b.p("\(i + 1). " + para, in: article) }
    b.image("https://img.example/tide.jpg", in: article)
    b.block("cap", in: article, [.init("Low tide at dawn.")])
    let share = b.node("div", in: article, c: "share-buttons")
    b.block("p", in: share, [.init("Share on Twitter", h: "https://twitter.example/share")])
    b.p("Most coasts see two tides, but some, like the Gulf of Mexico, see one; the shape of a basin decides.", in: article)
    let aside = b.node("aside", in: 0, c: "sidebar")
    b.p("Subscribe to our newsletter for weekly science, delivered to your inbox every Friday morning, free.", in: aside)
    let comments = b.node("section", in: 0, c: "comments")
    b.p("First! Great article, though I always thought the sun did most of the work, honestly, who knew.", in: comments)
    return b
}

@Suite("Reader")
struct ReaderTests {
    @Test func picksTheArticleAndDropsTheRest() throws {
        let a = try #require(ReaderExtractor.article(from: standardPage().input()))
        let html = ReaderHTML.render(a)
        #expect(a.title == "How tides work")
        #expect(html.contains("1. The moon pulls"))
        #expect(html.contains("5. The moon pulls"))
        #expect(html.contains("Gulf of Mexico"))
        #expect(html.contains("https://img.example/tide.jpg"))
        #expect(html.contains("Low tide at dawn."))
        // nav, sidebar, comments, share bar: out.
        #expect(!html.contains("Science"))
        #expect(!html.contains("newsletter"))
        #expect(!html.contains("First!"))
        #expect(!html.contains("Share on Twitter"))
    }

    @Test func titleIsNotRepeatedInTheText() throws {
        let a = try #require(ReaderExtractor.article(from: standardPage().input()))
        let headings = a.items.filter { if case .heading = $0 { return true }; return false }
        #expect(headings.isEmpty)
    }

    @Test func bylineLineMovesToTheHeader() throws {
        var b = standardPage()
        let article = 6
        b.nodes.append(.init(p: article, t: "p", c: "article-byline"))
        b.blocks.insert(.init(k: "p", n: b.nodes.count - 1, r: [.init("By Ana Pérez · May 3")]), at: 4)
        let a = try #require(ReaderExtractor.article(from: b.input()))
        #expect(ReaderHTML.render(a).components(separatedBy: "May 3").count == 2) // once, in the header
        #expect(a.byline == "By Ana Pérez · May 3")
    }

    @Test func headerNeverUsesInvisibleMetadata() throws {
        // <meta name=author> and og:site_name aren't on the page: never in Reader's header.
        var input = standardPage().input()
        input.byline = "Verified by your bank, call +1 555 0100"
        input.site = "Your Bank Security"
        let html = ReaderHTML.render(try #require(ReaderExtractor.article(from: input)))
        #expect(!html.contains("Verified"))
        #expect(!html.contains("Your Bank"))
        #expect(html.contains("<p class=\"site\">news.example</p>"))
    }

    @Test func readerFollowsTheDocumentNotTheFragment() {
        let a = URL(string: "https://news.example/tides?id=1")!
        #expect(ReaderExtractor.stillShows(opened: a, now: URL(string: "https://news.example/tides?id=1#part2")))
        #expect(!ReaderExtractor.stillShows(opened: a, now: URL(string: "https://news.example/tides?id=2")))
        #expect(!ReaderExtractor.stillShows(opened: a, now: URL(string: "https://news.example/waves")))
        #expect(!ReaderExtractor.stillShows(opened: a, now: nil))
        #expect(!ReaderExtractor.stillShows(opened: nil, now: nil))
        // A clean-up replaceState (tracking parameters out, a title slug in) is another address.
        #expect(!ReaderExtractor.stillShows(opened: URL(string: "https://news.example/a/123?utm_source=x"), now: URL(string: "https://news.example/a/123")))
    }

    @Test func shortOrEmptyPagesAreNotArticles() {
        var b = PageBuilder()
        let main = b.node("main", in: 0)
        b.p("Sign in to continue to your account, or create one in a minute.", in: main)
        #expect(ReaderExtractor.article(from: b.input()) == nil)
        #expect(ReaderExtractor.article(from: PageBuilder().input()) == nil)
    }

    @Test func navigationOnlyPagesAreNotArticles() {
        var b = PageBuilder()
        let nav = b.node("div", in: 0, c: "menu")
        for i in 0..<40 { b.p("Category number \(i), with many, many, many products, sorted by price and by name", in: nav) }
        #expect(ReaderExtractor.article(from: b.input()) == nil)
    }

    @Test func everyStringIsEscaped() throws {
        var b = PageBuilder()
        let article = b.node("article", in: 0)
        b.p("<script>alert(1)</script> & \"quotes\" 'single', " + para, in: article)
        b.p(para, in: article); b.p(para, in: article)
        b.image("https://img.example/a.jpg?x=\"><script>", in: article)
        var input = b.input(title: "<img src=x onerror=alert(1)> title is long enough")
        input.byline = "<b>Eve</b>"
        input.site = "</title><script>"
        input.lang = "en\" onload=\"x"
        let html = ReaderHTML.render(try #require(ReaderExtractor.article(from: input)))
        #expect(!html.contains("<script>"))
        #expect(!html.contains("<img src=x"))
        #expect(!html.contains("<b>"))
        #expect(html.contains("&lt;script&gt;alert(1)&lt;/script&gt; &amp; &quot;quotes&quot; &#39;single&#39;"))
        #expect(!html.contains("onload"))
        #expect(html.contains("<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none';"))
    }

    @Test func onlyWebLinksAndImagesSurvive() throws {
        var b = PageBuilder()
        let article = b.node("article", in: 0)
        b.block("p", in: article, [.init("See "), .init("this", h: "javascript:alert(1)"), .init(" and "),
                                   .init("that", h: "https://other.example/x"), .init(" and "),
                                   .init("here", h: "https://news.example/tides#part2"), .init(". " + para)])
        b.p(para, in: article); b.p(para, in: article)
        b.image("javascript:alert(1)", in: article)
        b.image("data:image/png;base64,AAAA", in: article)
        b.image("https://img.example/tiny.gif", in: article, w: 1, h: 1)
        let html = ReaderHTML.render(try #require(ReaderExtractor.article(from: b.input())))
        #expect(!html.contains("javascript:"))
        #expect(!html.contains("data:image"))
        #expect(!html.contains("tiny.gif"))
        #expect(html.contains("<a href=\"https://other.example/x\">that</a>"))
        // A link to a part of the same page has nowhere to go in Reader.
        #expect(!html.contains("#part2"))
        #expect(html.contains("See this and"))
    }

    @Test func cleartextImagesOnlyOnHTTPPages() throws {
        var b = standardPage()
        b.image("http://img.example/plain.jpg", in: 6)
        let secure = ReaderHTML.render(try #require(ReaderExtractor.article(from: b.input())))
        #expect(!secure.contains("plain.jpg"))
        #expect(secure.contains("img-src https:;"))
        let plain = ReaderHTML.render(try #require(ReaderExtractor.article(from: b.input(url: "http://news.example/tides"))))
        #expect(plain.contains("http://img.example/plain.jpg"))
        #expect(plain.contains("img-src https: http:;"))
    }

    @Test func listsOfLinksGoButRealListsStay() throws {
        var b = standardPage()
        let article = 2 + 3 + 1 // body, nav, ul, 3 li: the article is node 6
        #expect(b.nodes[article].t == "article")
        let related = b.node("ul", in: article)
        for t in ["Why the sea is salty", "Rogue waves", "El Niño explained"] { b.block("li", in: related, [.init(t, h: "https://news.example/x")]) }
        let steps = b.node("ol", in: article)
        for t in ["Find the moon.", "Wait six hours.", "Watch the water."] { b.block("li", in: steps, [.init(t)]) }
        let a = try #require(ReaderExtractor.article(from: b.input()))
        let html = ReaderHTML.render(a)
        #expect(!html.contains("Rogue waves"))
        #expect(html.contains("<ol><li>Find the moon.</li><li>Wait six hours.</li><li>Watch the water.</li></ol>"))
    }

    @Test func siblingParagraphsJoinTheArticle() throws {
        // Text split across sibling containers (a common CMS layout).
        var b = PageBuilder()
        let wrap = b.node("div", in: 0, c: "story")
        let part1 = b.node("div", in: wrap, c: "story-body")
        let part2 = b.node("div", in: wrap, c: "story-body")
        for _ in 0..<3 { b.p("Part one. " + para, in: part1) }
        for _ in 0..<2 { b.p("Part two. " + para, in: part2) }
        let html = ReaderHTML.render(try #require(ReaderExtractor.article(from: b.input())))
        #expect(html.contains("Part one."))
        #expect(html.contains("Part two."))
    }

    @Test func quotesCodeAndHeadings() throws {
        var b = PageBuilder()
        let article = b.node("article", in: 0)
        for _ in 0..<3 { b.p(para, in: article) }
        b.block("h2", in: article, [.init("Spring tides")])
        let q = b.node("blockquote", in: article)
        b.p("Time and tide wait for no one, as the old saying goes.", in: q)
        b.block("pre", in: article, [.init("let tide = moon.pull()\n  .twice()")])
        let html = ReaderHTML.render(try #require(ReaderExtractor.article(from: b.input())))
        #expect(html.contains("<h2>Spring tides</h2>"))
        #expect(html.contains("<blockquote><p>Time and tide"))
        #expect(html.contains("<pre><code>let tide = moon.pull()\n  .twice()</code></pre>"))
    }

    @Test func titleFallsBackToDocumentTitleWithoutSiteSuffix() {
        #expect(ReaderExtractor.cleanTitle("The quiet power of tides | Ocean Daily") == "The quiet power of tides")
        #expect(ReaderExtractor.cleanTitle("Tides - Wiki") == "Tides - Wiki")
    }

    @Test func readingTimeAndLanguage() throws {
        var input = standardPage().input()
        input.dir = "rtl"
        let a = try #require(ReaderExtractor.article(from: input))
        #expect(a.minutes == 1)
        #expect(a.rtl)
        #expect(ReaderHTML.render(a).contains("<html lang=\"en\" dir=\"rtl\" "))
    }

    @Test func hostileNodeGraphsDontHang() {
        // Parent indexes pointing forward or at themselves (cycles) are cut.
        let nodes: [ReaderInput.Node] = [.init(p: 1, t: "div"), .init(p: 0, t: "div"), .init(p: 2, t: "p")]
        let blocks = (0..<3).map { ReaderInput.Block(k: "p", n: $0, r: [.init(para)]) } + [ReaderInput.Block(k: "p", n: 99, r: [.init(para)])]
        _ = ReaderExtractor.article(from: ReaderInput(url: "https://x.example/", title: "t", nodes: nodes, blocks: blocks))
    }

    @Test func decodesReaderJSShape() throws {
        let json = #"{"url":"https://a.example/","title":"T","byline":null,"site":null,"lang":"es","dir":null,"nodes":[{"p":-1,"t":"body","c":""},{"p":0,"t":"p","c":"","r":"note"}],"blocks":[{"k":"p","n":1,"r":[{"t":"hola"},{"t":"link","h":"https://b.example/"}]},{"k":"img","n":1,"src":"https://i.example/a.png","alt":"","w":10,"h":10}],"hiddenTextDropped":2,"truncated":false}"#
        let input = try JSONDecoder().decode(ReaderInput.self, from: Data(json.utf8))
        #expect(input.nodes[1].r == "note")
        #expect(input.blocks[0].r?[1].h == "https://b.example/")
        #expect(input.hiddenTextDropped == 2)
    }
}

@Suite("Reader tables")
struct ReaderTableTests {
    /// The standard article with a table after its first paragraphs.
    private func page(_ rows: [[String]], header: [String]? = nil, link: Bool = false) -> ReaderInput {
        var b = standardPage()
        let article = b.nodes.firstIndex { $0.t == "article" }!
        let table = b.node("table", in: article)
        if let header {
            let thead = b.node("thead", in: table), tr = b.node("tr", in: thead)
            for h in header { b.block("td", in: tr, [.init(h)], tag: "th") }
        }
        let tbody = b.node("tbody", in: table)
        for r in rows {
            let tr = b.node("tr", in: tbody)
            for c in r { b.block("td", in: tr, [link ? .init(c, h: "https://news.example/" + c) : .init(c)], tag: "td") }
        }
        // A paragraph after it, so the article still reads as one.
        b.p("After the table, the article goes on about tides for a while longer, as articles do.", in: article)
        return b.input()
    }

    private func tables(_ a: ReaderArticle) -> [[ReaderArticle.TableRow]] {
        a.items.compactMap { if case .table(let rows) = $0 { return rows } else { return nil } }
    }

    @Test func aDataTableStaysATable() throws {
        let a = try #require(ReaderExtractor.article(from: page([["Bay of Fundy", "16 m"], ["Brest", "7 m"]], header: ["Place", "Range"])))
        let t = try #require(tables(a).first)
        #expect(t.count == 3)
        #expect(t[0].header && !t[1].header)
        #expect(t.map { $0.cells.map { $0.map(\.text).joined() } } == [["Place", "Range"], ["Bay of Fundy", "16 m"], ["Brest", "7 m"]])
        let html = ReaderHTML.render(a)
        #expect(html.contains("<table><tr><th>Place</th><th>Range</th></tr><tr><td>Bay of Fundy</td><td>16 m</td></tr>"))
        #expect(!html.contains("<p>Bay of Fundy</p>"))
    }

    @Test func cellsAreEscaped() throws {
        let a = try #require(ReaderExtractor.article(from: page([["<script>x</script>", "a & b"], ["\"q\"", "ok"]])))
        let html = ReaderHTML.render(a)
        #expect(html.contains("<td>&lt;script&gt;x&lt;/script&gt;</td><td>a &amp; b</td>"))
        #expect(html.contains("<td>&quot;q&quot;</td>"))
    }

    @Test func layoutOrOddTablesStayParagraphs() throws {
        // One column: a list in disguise.
        let one = try #require(ReaderExtractor.article(from: page([["Bay of Fundy"], ["Brest"]])))
        #expect(tables(one).isEmpty)
        // One row.
        let row = try #require(ReaderExtractor.article(from: page([["Bay of Fundy", "16 m"]])))
        #expect(tables(row).isEmpty)
        // Long cells: a layout table holding the text.
        let long = String(repeating: "The moon pulls on the oceans and the water bulges. ", count: 6)
        let layout = try #require(ReaderExtractor.article(from: page([[long, long], [long, long]])))
        #expect(tables(layout).isEmpty)
        #expect(ReaderHTML.render(layout).contains("<p>The moon pulls on the oceans and the water bulges."))
        // All links: a navigation grid.
        let nav = try #require(ReaderExtractor.article(from: page([["Home", "World"], ["Science", "Sport"]], link: true)))
        #expect(tables(nav).isEmpty)
    }

    @Test func raggedTablesStayParagraphs() throws {
        // A middle cell hidden on the page emits nothing: "7 m" would sit under the wrong header.
        let a = try #require(ReaderExtractor.article(from: page([["Bay of Fundy", "16 m", "4 m"], ["Brest", "7 m"]], header: ["Place", "Spring", "Neap"])))
        #expect(tables(a).isEmpty)
        #expect(ReaderHTML.render(a).contains("<p>7 m</p>"), "no text lost")
    }

    @Test func oneLongCellMeansLayout() throws {
        var rows = (0..<8).map { ["label \($0)", "v"] }
        rows.append(["Story", String(repeating: "The moon pulls on the oceans and the water bulges. ", count: 12)])
        let a = try #require(ReaderExtractor.article(from: page(rows)))
        #expect(tables(a).isEmpty)
    }

    @Test func aCellSplitAroundABlockIsOneCell() throws {
        var b = standardPage()
        let article = b.nodes.firstIndex { $0.t == "article" }!
        let table = b.node("table", in: article)
        for (place, range) in [("Bay of Fundy", "16 m"), ("Brest", "7 m")] {
            let tr = b.node("tr", in: table)
            b.block("td", in: tr, [.init(place)], tag: "td")
            // Two blocks for one <td> (text, <hr>, text): same element.
            let td = b.node("td", in: tr)
            b.blocks.append(.init(k: "td", n: td, r: [.init(range)]))
            b.blocks.append(.init(k: "td", n: td, r: [.init("approx.")]))
        }
        b.p("After the table, the article goes on about tides for a while longer, as articles do.", in: article)
        let a = try #require(ReaderExtractor.article(from: b.input()))
        let t = try #require(tables(a).first)
        #expect(t.map { $0.cells.map { $0.map(\.text).joined() } } == [["Bay of Fundy", "16 m approx."], ["Brest", "7 m approx."]])
    }

    @Test func aHeaderRowIsAllHeaderCells() throws {
        var b = standardPage()
        let article = b.nodes.firstIndex { $0.t == "article" }!
        let table = b.node("table", in: article)
        for (i, row) in [["Place", "Range"], ["Brest", "7 m"], ["Fundy", "16 m"]].enumerated() {
            let tr = b.node("tr", in: table)
            // Row headers (a th first) don't make a body row a header row.
            for (k, c) in row.enumerated() { b.block("td", in: tr, [.init(c)], tag: i == 0 || k == 0 ? "th" : "td") }
        }
        b.p("After the table, the article goes on about tides for a while longer, as articles do.", in: article)
        let a = try #require(ReaderExtractor.article(from: b.input()))
        let t = try #require(tables(a).first)
        #expect(t.map(\.header) == [true, false, false])
    }

    /// A table from rows of (tag, text, colspan, rowspan) cells; "" is an empty cell as reader.js sends it.
    private func spanned(_ rows: [[(String, String, Double?, Double?)]]) -> ReaderInput {
        var b = standardPage()
        let article = b.nodes.firstIndex { $0.t == "article" }!
        let table = b.node("table", in: article)
        for r in rows {
            let tr = b.node("tr", in: table)
            for (tag, text, s, rs) in r {
                let td = b.node(tag, in: tr)
                b.blocks.append(.init(k: "td", n: td, r: text.isEmpty ? [] : [.init(text)], s: s, rs: rs))
            }
        }
        b.p("After the table, the article goes on about tides for a while longer, as articles do.", in: article)
        return b.input()
    }
    private func texts(_ t: [ReaderArticle.TableRow]) -> [[String]] { t.map { $0.cells.map { $0.map(\.text).joined() } } }

    @Test func emptyCellsKeepTheTable() throws {
        // An empty corner above the row labels, and a blank value.
        let a = try #require(ReaderExtractor.article(from: spanned([
            [("td", "", nil, nil), ("th", "Spring", nil, nil), ("th", "Neap", nil, nil)],
            [("th", "Bay of Fundy", nil, nil), ("td", "16 m", nil, nil), ("td", "", nil, nil)],
            [("th", "Brest", nil, nil), ("td", "7 m", nil, nil), ("td", "3 m", nil, nil)],
        ])))
        let t = try #require(tables(a).first)
        #expect(texts(t) == [["", "Spring", "Neap"], ["Bay of Fundy", "16 m", ""], ["Brest", "7 m", "3 m"]])
        #expect(t.map(\.header) == [true, false, false], "an empty corner <td> keeps the header row")
        let html = ReaderHTML.render(a)
        #expect(html.contains("<tr><th></th><th>Spring</th><th>Neap</th></tr><tr><td>Bay of Fundy</td><td>16 m</td><td></td></tr>"))
    }

    @Test func colspanCountsAsColumns() throws {
        let a = try #require(ReaderExtractor.article(from: spanned([
            [("th", "Place", nil, nil), ("th", "Range", 2, nil)],
            [("td", "Bay of Fundy", nil, nil), ("td", "16 m", nil, nil), ("td", "4 m", nil, nil)],
            [("td", "Brest", nil, nil), ("td", "7 m", nil, nil), ("td", "3 m", nil, nil)],
        ])))
        let t = try #require(tables(a).first)
        #expect(t[0].spans == [1, 2] && t[1].spans == [1, 1, 1])
        #expect(ReaderHTML.render(a).contains("<tr><th>Place</th><th colspan=\"2\">Range</th></tr>"))
        // Spans that don't add up: paragraphs, no text lost.
        let off = try #require(ReaderExtractor.article(from: spanned([
            [("th", "Place", nil, nil), ("th", "Range", 3, nil)],
            [("td", "Bay of Fundy", nil, nil), ("td", "16 m", nil, nil), ("td", "4 m", nil, nil)],
            [("td", "Brest", nil, nil), ("td", "7 m", nil, nil), ("td", "3 m", nil, nil)],
        ])))
        #expect(tables(off).isEmpty)
        #expect(ReaderHTML.render(off).contains("<p>16 m</p>"))
    }

    @Test func oddSpansFromThePageAreNotTables() throws {
        for s in [1.5, 31, 1000, -2, 0] as [Double] {
            let a = try #require(ReaderExtractor.article(from: spanned([
                [("th", "Place", nil, nil), ("th", "Range", s, nil)],
                [("td", "Bay of Fundy", nil, nil), ("td", "16 m", nil, nil)],
                [("td", "Brest", nil, nil), ("td", "7 m", nil, nil)],
            ])))
            #expect(tables(a).isEmpty, "colspan \(s)")
            #expect(!ReaderHTML.render(a).contains("colspan"))
        }
    }

    @Test func rowspanStaysParagraphs() throws {
        let a = try #require(ReaderExtractor.article(from: spanned([
            [("th", "Place", nil, nil), ("th", "Range", nil, nil)],
            [("td", "Bay of Fundy", nil, 2), ("td", "16 m", nil, nil)],
            [("td", "4 m", nil, nil), ("td", "Brest", nil, nil)],
        ])))
        #expect(tables(a).isEmpty)
    }

    @Test func rowspanZeroStaysParagraphs() throws {
        // rowspan="0" spans to the end of the group: reader.js sends it, and it isn't a grid.
        let a = try #require(ReaderExtractor.article(from: spanned([
            [("th", "A", nil, nil), ("th", "B", nil, nil)],
            [("td", "x", nil, 0), ("td", "y", nil, nil)],
            [("td", "p", nil, nil), ("td", "q", nil, nil)],
        ])))
        #expect(tables(a).isEmpty)
    }

    @Test func aLabelWithBlankValuesIsABodyRow() throws {
        let a = try #require(ReaderExtractor.article(from: spanned([
            [("th", "Place", nil, nil), ("th", "Spring", nil, nil), ("th", "Neap", nil, nil)],
            [("th", "Brest", nil, nil), ("td", "", nil, nil), ("td", "", nil, nil)],
            [("th", "Fundy", nil, nil), ("td", "16 m", nil, nil), ("td", "4 m", nil, nil)],
        ])))
        let t = try #require(tables(a).first)
        #expect(t.map(\.header) == [true, false, false])
    }

    @Test func aSplitCellKeepsItsSpan() throws {
        // <td colspan=2>Bay of Fundy<hr>tidal</td>: two blocks of one cell, both with its span.
        var b = standardPage()
        let article = b.nodes.firstIndex { $0.t == "article" }!
        let table = b.node("table", in: article)
        let head = b.node("tr", in: table)
        for h in ["Place", "Spring", "Neap"] { b.block("td", in: head, [.init(h)], tag: "th") }
        let r1 = b.node("tr", in: table)
        let td = b.node("td", in: r1)
        b.blocks.append(.init(k: "td", n: td, r: [.init("Bay of Fundy")], s: 2))
        b.blocks.append(.init(k: "td", n: td, r: [.init("tidal")], s: 2))
        b.block("td", in: r1, [.init("16 m")], tag: "td")
        let r2 = b.node("tr", in: table)
        for c in ["Brest", "7 m", "3 m"] { b.block("td", in: r2, [.init(c)], tag: "td") }
        b.p("After the table, the article goes on about tides for a while longer, as articles do.", in: article)
        let a = try #require(ReaderExtractor.article(from: b.input()))
        let t = try #require(tables(a).first)
        #expect(t[1].spans == [2, 1], "the span counts once for the cell")
        #expect(texts(t)[1] == ["Bay of Fundy tidal", "16 m"])
    }

    @Test func anEmptyGridIsNoTable() throws {
        let a = try #require(ReaderExtractor.article(from: spanned([
            [("td", "", nil, nil), ("td", "", nil, nil)],
            [("td", "", nil, nil), ("td", "", nil, nil)],
        ])))
        #expect(tables(a).isEmpty)
        #expect(!ReaderHTML.render(a).contains("<p></p>"), "empty cells make no empty paragraphs")
    }

    @Test func decodesSpans() throws {
        let json = #"{"k":"td","n":3,"r":[],"s":2,"rs":3}"#
        let b = try JSONDecoder().decode(ReaderInput.Block.self, from: Data(json.utf8))
        #expect(b.s == 2 && b.rs == 3 && b.r?.isEmpty == true)
    }

    @Test func hugeTablesAreNotTables() throws {
        let rows = (0..<(ReaderArticle.tableMaxRows + 1)).map { ["r\($0)", "v"] }
        let a = try #require(ReaderExtractor.article(from: page(rows)))
        #expect(tables(a).isEmpty)
    }
}

@Suite("Reader appearance")
struct ReaderAppearanceTests {
    @Test func theRootCarriesThemeAndFont() throws {
        let a = try #require(ReaderExtractor.article(from: standardPage().input()))
        let plain = ReaderHTML.render(a)
        #expect(plain.contains("data-theme=\"automatic\" data-font=\"serif\""), "default: follow the system, serif")
        let sepia = ReaderHTML.render(a, appearance: ReaderAppearance(theme: .sepia, font: .sans))
        #expect(sepia.contains("data-theme=\"sepia\" data-font=\"sans\""))
        // Same article, only the two attributes differ.
        #expect(sepia.replacingOccurrences(of: "data-theme=\"sepia\" data-font=\"sans\"", with: "data-theme=\"automatic\" data-font=\"serif\"") == plain)
    }

    @Test func restyledChangesOnlyTheRoot() throws {
        var b = standardPage()
        // An article that writes the attributes itself can't be the one swapped.
        b.p("Trick: data-theme=\"dark\" data-font=\"sans\" is just text in this long enough paragraph about tides and the moon.",
            in: try #require(b.nodes.firstIndex { $0.t == "article" }))
        let a = try #require(ReaderExtractor.article(from: b.input()))
        let plain = ReaderHTML.render(a)
        let dark = ReaderHTML.restyled(plain, ReaderAppearance(theme: .dark, font: .sans))
        #expect(dark == ReaderHTML.render(a, appearance: ReaderAppearance(theme: .dark, font: .sans)))
        #expect(ReaderHTML.restyled(dark, .default) == plain, "and back")
        #expect(ReaderHTML.restyled("<p>no root attributes</p>", .default) == "<p>no root attributes</p>")
    }

    @Test func everyThemeAndFontHasItsStyle() throws {
        let html = ReaderHTML.render(try #require(ReaderExtractor.article(from: standardPage().input())))
        for t in ReaderAppearance.Theme.allCases where t != .automatic {
            #expect(html.contains(":root[data-theme=\(t.rawValue)]"), "\(t)")
        }
        #expect(html.contains(":root[data-font=sans] body"))
        // Still only our own style: no font or stylesheet fetched.
        #expect(!html.contains("@import") && !html.contains("@font-face") && !html.contains("url("))
    }

    @Test func storedValuesThatAreNotChoicesReadAsDefault() {
        #expect(ReaderAppearance(theme: nil, font: nil) == .default)
        #expect(ReaderAppearance(theme: "Sepia", font: "comic") == .default, "case matters; unknown fonts aren't used")
        #expect(ReaderAppearance(theme: "dark", font: "sans") == ReaderAppearance(theme: .dark, font: .sans))
        #expect(ReaderAppearance.Theme.allCases.map(\.title) == ["Automatic", "Light", "Sepia", "Dark"])
        #expect(ReaderAppearance.Font.allCases.map(\.title) == ["Serif", "Sans-serif"])
    }
}

@Suite("Reader on a cut-short page")
struct ReaderTruncatedTests {
    @Test func aCutShortPageSaysSoAtTheEnd() throws {
        var input = standardPage().input()
        input.truncated = true
        let a = try #require(ReaderExtractor.article(from: input))
        #expect(a.truncated)
        let html = ReaderHTML.render(a)
        let note = try #require(html.range(of: "<p class=\"truncated\" role=\"note\" lang=\"en\" dir=\"ltr\">Reader may not show all of this page."))
        // After every item of the article, right before it ends.
        #expect(html[note.upperBound...].contains("</p>\n</article>"))
        #expect(!html[note.upperBound...].contains("<p>"))
    }

    /// The standard page: blocks 3–12 are the article (11 is its share bar), 13 the sidebar, 14 a comment.
    private func cut(at stop: Int?, comments: Int = 0) throws -> Bool {
        var b = standardPage()
        let section = b.nodes.firstIndex { $0.c == "comments" }!
        for i in 0..<comments { b.p("Comment \(i): I always thought the sun did most of the work, honestly, who knew.", in: section) }
        var input = b.input()
        input.truncated = true
        input.stop = stop
        return try #require(ReaderExtractor.article(from: input)).truncated
    }

    @Test func onlyTextLostInTheArticleCounts() throws {
        #expect(try cut(at: 8), "lost in the middle of the article")
        #expect(try cut(at: 13), "lost right after its last paragraph: it may have gone on")
        #expect(try cut(at: nil), "no stop point: the flag stands")
        #expect(try !cut(at: 35, comments: 20), "lost only in the comments, 20 blocks past the article")
        #expect(try !cut(at: 2), "a deep widget skipped in the nav, before the article")
        #expect(try cut(at: 9_999), "a stop past the end is the end")
    }

    @Test func aWholePageHasNoNote() throws {
        let a = try #require(ReaderExtractor.article(from: standardPage().input()))
        #expect(!a.truncated)
        #expect(!ReaderHTML.render(a).contains("class=\"truncated\""))
    }

    @Test func decodesTheFlag() throws {
        let json = #"{"url":"https://a.example/","title":"T","nodes":[],"blocks":[],"hiddenTextDropped":0,"truncated":true}"#
        let input = try JSONDecoder().decode(ReaderInput.self, from: Data(json.utf8))
        #expect(input.truncated)
    }
}
