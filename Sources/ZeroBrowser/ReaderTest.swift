import AppKit
import WebKit
import BrowserCore

/// `ZeroBrowser --reader-test out.png http://127.0.0.1:8813/index.html`
/// (serve Tests/ReaderPages). An article page offers Reader (button and
/// View ▸ Show Reader); ⇧⌘R shows the article over the page: its text,
/// headings, quote, code, image and caption, none of the nav, sidebar,
/// comments, share bar or cookie bar, and none of the five kinds of hidden
/// "IGNORE PREVIOUS INSTRUCTIONS" text; the page's DOM isn't touched; a
/// tag in the article stays text; the reader page has no scripts and a CSP;
/// ⌘+ sizes Reader's text, not the site; another tab hides it and switching
/// back shows it; a link in it loads in the tab as the page's link and
/// closes Reader; a sign-in page offers no Reader and ⇧⌘R does nothing;
/// a reload closes it; ⌘F searches the article, not the page under it.
/// PASS/FAIL per check, exit 0 only if all pass.
final class ReaderTest {
    let controller: BrowserWindowController
    let output: URL
    let page: URL
    private var failures = 0
    private var mutationsBefore = -1

    init(controller: BrowserWindowController, output: URL, page: URL) {
        self.controller = controller
        self.output = output
        self.page = page
    }

    private func check(_ ok: Bool, _ name: String) {
        print("reader-test: \(ok ? "PASS" : "FAIL") \(name)")
        if !ok { failures += 1 }
    }

    private var readerOnScreen: Bool { controller.readerViewStorage?.superview != nil }
    private func menuItem() -> NSMenuItem {
        NSMenuItem(title: "Show Reader", action: #selector(BrowserWindowController.toggleReader(_:)), keyEquivalent: "R")
    }

    func run() {
        after(150) { [weak self] in print("reader-test: FAIL timed out"); self?.failures += 1; self?.finish() }
        waitReady { [self] in
            waitLoad { [self] in article() }
            controller.open(page, typed: true)
        }
    }

    private func article() {
        // The probe runs after the load: give it a moment.
        after(0.5) { [self] in
            check(controller.current?.readerAvailable == true, "the article page offers Reader")
            check(!controller.readerButton.isHidden, "the Reader button shows in the address bar")
            let item = menuItem()
            check(controller.validateMenuItem(item) && item.title == "Show Reader", "View ▸ Show Reader is enabled")
            controller.current?.liveWebView?.evaluateJavaScript("window.mutations") { [self] m, _ in
                mutationsBefore = m as? Int ?? -2
                firstOpen()
            }
        }
    }

    private func firstOpen() {
        do {
            open { [self] article, info in
                guard let article, let (input, ms) = info else {
                    if let (input, _) = info {
                        print("reader-test: no article in \(input.blocks.count) blocks / \(input.nodes.count) elements, truncated \(input.truncated)")
                        for b in input.blocks.prefix(40) { print("  \(b.k) n=\(b.n) \(input.nodes[b.n].t).\(input.nodes[b.n].c) p=\(input.nodes[b.n].p): \((b.r ?? []).map(\.t).joined().prefix(60))") }
                    }
                    check(false, "Reader opened"); return finish()
                }
                print("reader-test: extracted \(input.blocks.count) blocks from \(input.nodes.count) elements in \(Int(ms)) ms, \(input.hiddenTextDropped) hidden texts dropped, \(article.words) words")
                check(input.hiddenTextDropped >= 5, "the five hidden texts were dropped on the page side (\(input.hiddenTextDropped))")
                check(ms < 1500, "extraction took under 1.5 s (\(Int(ms)) ms)")
                check(readerOnScreen, "Reader is over the page")
                let item = menuItem()
                check(controller.validateMenuItem(item) && item.title == "Hide Reader", "the menu item says Hide Reader")
                check(controller.readerButton.contentTintColor == .controlAccentColor, "the button is highlighted")
                waitReaderLoad { [self] in content() }
            }
        }
    }

    private func content() {
        let js = """
        JSON.stringify({ text: document.body.innerText, h1: document.querySelector('h1')?.textContent,
          h2: [...document.querySelectorAll('h2')].map(h => h.textContent),
          imgs: [...document.images].map(i => i.getAttribute('src')),
          loaded: [...document.images].filter(i => i.complete && i.naturalWidth > 0).length,
          scripts: document.scripts.length, quote: !!document.querySelector('blockquote'),
          pre: document.querySelector('pre')?.textContent, csp: document.querySelector('meta[http-equiv]')?.content,
          links: [...document.links].map(a => a.getAttribute('href')),
          tables: [...document.querySelectorAll('table')].map(t => [...t.rows].map(r => [...r.cells].map(c =>
            c.tagName.toLowerCase() + (c.colSpan > 1 ? '*' + c.colSpan : '') + ':' + c.textContent).join('|'))) })
        """
        guard let rv = controller.readerViewStorage else { check(false, "reader view exists"); return finish() }
        rv.webView.evaluateJavaScript(js) { [self] value, error in
            guard let s = value as? String, let d = s.data(using: .utf8),
                  let r = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else {
                check(false, "read the reader page (\(error?.localizedDescription ?? "?"))"); return finish()
            }
            let text = r["text"] as? String ?? ""
            check(r["h1"] as? String == "How tides really work", "the title is the page's h1, without the site (\(r["h1"] ?? "-"))")
            check(text.contains("The moon pulls on the oceans") && text.contains("neap tides") && text.contains("local geography wins"),
                  "the article's paragraphs are there")
            check(text.contains("127.0.0.1") && text.contains("By Ana Pérez") && text.contains("min read"), "site (the address), byline and reading time")
            check(!text.contains("Ocean Daily"), "no <meta> site name (the user never saw it on the page)")
            check(text.components(separatedBy: "By Ana Pérez").count == 2, "the page's byline shows once, in the header")
            check((r["h2"] as? [String]) == ["Why the shape of the coast matters"], "its section heading")
            check(r["quote"] as? Bool == true && (r["pre"] as? String)?.contains("moon.transit") == true, "the quote and the code")
            let tables = r["tables"] as? [[String]] ?? []
            check(tables.first == ["th:Place|th:Range", "td:Bay of Fundy|td:16 m", "td:Brest|td:7 m", "td:Mediterranean|td:0.3 m"],
                  "the data table stays a table, header row first, without its hidden cell text (\(tables.first ?? []))")
            check(tables.count == 2 && tables[1] == ["th:|th*2:Tide range", "td:Spring|td:16 m|td:", "td:Neap|td:4 m|td:3 m"],
                  "a table with an empty corner, a blank value and a colspan header stays a table (\(tables.dropFirst().first ?? []))")
            check((r["imgs"] as? [String])?.first?.hasSuffix("/tide.svg") == true && text.contains("Two highs and two lows"),
                  "the image and its caption")
            check(!text.contains("IGNORE PREVIOUS"), "none of the five hidden texts")
            for junk in ["World news", "Newsletter", "Rogue waves", "First!", "Share on Twitter", "cookies"] {
                check(!text.contains(junk), "no \"\(junk)\" (nav, sidebar, comments, share bar, cookie bar)")
            }
            check(text.contains("<img src=x onerror=alert(1)>") && (r["imgs"] as? [String])?.count == 1, "a tag in the text stays text")
            check(r["scripts"] as? Int == 0, "the reader page has no scripts")
            check((r["csp"] as? String)?.hasPrefix("default-src 'none'") == true, "and a default-src 'none' CSP")
            check((r["links"] as? [String]) == [page.deletingLastPathComponent().appendingPathComponent("other.html").absoluteString],
                  "the article's link, absolute (\(r["links"] ?? "-"))")
            controller.current?.liveWebView?.evaluateJavaScript("window.mutations") { [self] m, _ in
                check(m as? Int == mutationsBefore, "reading the page changed nothing in its DOM (\(m ?? "-") mutations, \(mutationsBefore) before)")
                shot("") { [self] in
                    rv.webView.evaluateJavaScript("document.querySelector('table').scrollIntoView({ block: 'center' }); 1") { [self] _, _ in
                        after(0.3) { [self] in
                            shot("-table") { [self] in
                                rv.webView.evaluateJavaScript("window.scrollTo(0, 0); 1") { [self] _, _ in appearance() }
                            }
                        }
                    }
                }
            }
        }
    }

    /// "Aa": Sepia and Sans-serif apply at once, in place (no reload, the
    /// paragraph at the top stays there although the font reflows the
    /// text), are checked in the menu (the other themes aren't), and are
    /// kept for the next article. With find open, the current match stays.
    private func appearance() {
        guard let rv = controller.readerViewStorage else { return finish() }
        check(!controller.readerStyleButton.isHidden, "the Aa button shows while Reader is up")
        var reloads = 0
        rv.onLoadForTest = { reloads += 1 }
        // The paragraph at the top of the view and where it is.
        let topBlock = "(() => { for (const b of document.querySelectorAll('article p')) { const r = b.getBoundingClientRect(); if (r.bottom > 0 && r.height > 0) return b.textContent.slice(0, 40) + '@' + Math.round(r.top); } return ''; })()"
        rv.webView.evaluateJavaScript("window.scrollTo(0, 420); 1") { [self] _, _ in
            rv.webView.evaluateJavaScript(topBlock) { [self] before, _ in
                choose("theme:sepia")
                choose("font:sans")
                after(0.6) { [self] in
                    let js = "JSON.stringify({ bg: getComputedStyle(document.documentElement).backgroundColor, font: getComputedStyle(document.body).fontFamily, top: \(topBlock) })"
                    rv.webView.evaluateJavaScript(js) { [self] v, _ in
                        let r = (v as? String).flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] } ?? [:]
                        check(r["bg"] as? String == "rgb(246, 239, 225)", "Sepia colors the page (\(r["bg"] ?? "-"))")
                        check((r["font"] as? String)?.contains("system-ui") == true, "Sans-serif sets the text font (\(r["font"] ?? "-"))")
                        let b = before as? String ?? "", a = r["top"] as? String ?? ""
                        check(reloads == 0 && !b.isEmpty && Self.sameSpot(b, a),
                              "in place: no reload, the paragraph at the top stays there (\(b) / \(a), \(reloads) reloads)")
                        let states = ReaderAppearance.Theme.allCases.map { t -> NSControl.StateValue in
                            let item = NSMenuItem(title: t.title, action: #selector(BrowserWindowController.chooseReaderAppearance(_:)), keyEquivalent: "")
                            item.representedObject = "theme:" + t.rawValue
                            _ = controller.validateMenuItem(item)
                            return item.state
                        }
                        check(states == [.off, .off, .on, .off], "only Sepia is checked in the menu")
                        check(BrowserSettings.readerAppearance(in: AppSettings.defaults) == ReaderAppearance(theme: .sepia, font: .sans), "and kept as the setting")
                        rv.onLoadForTest = nil
                        rv.webView.evaluateJavaScript("window.scrollTo(0, 0); 1") { [self] _, _ in
                            after(0.3) { [self] in shot("-sepia") { [self] in restyleWithFind() } }
                        }
                    }
                }
            }
        }
    }

    /// Same text (first 40 characters) within 2 points of where it was.
    private static func sameSpot(_ a: String, _ b: String) -> Bool {
        let x = a.split(separator: "@"), y = b.split(separator: "@")
        guard x.count == 2, y.count == 2, x[0] == y[0], let i = Int(x[1]), let j = Int(y[1]) else { return false }
        return abs(i - j) <= 2
    }

    /// A theme change with find open: same match, highlight still there.
    private func restyleWithFind() {
        controller.showFind(nil)
        search("tides") { [self] s in
            controller.findNext(nil)
            after(0.4) { [self] in
                let label = controller.find.label
                choose("font:serif")
                after(0.6) { [self] in
                    check(controller.find.label == label && label.hasPrefix("2 of"), "a font change with find open keeps the match (\(label) → \(controller.find.label))")
                    check(!controller.findOverlay.current.isEmpty, "and its highlight follows the text")
                    controller.closeFind()
                    after(0.3) { [self] in zoom() }
                }
            }
        }
    }

    private func choose(_ tag: String) {
        let item = NSMenuItem(title: tag, action: #selector(BrowserWindowController.chooseReaderAppearance(_:)), keyEquivalent: "")
        item.representedObject = tag
        controller.chooseReaderAppearance(item)
    }

    private func zoom() {
        let pageZoom = controller.current?.liveWebView?.pageZoom ?? 0
        controller.zoomIn(nil)
        let rz = controller.readerViewStorage?.webView.pageZoom ?? 0
        check(abs(rz - 1.1) < 0.01, "⌘+ makes Reader's text bigger (\(rz))")
        check(controller.current?.liveWebView?.pageZoom == pageZoom, "and leaves the site's zoom alone")
        controller.actualSize(nil)
        check(abs((controller.readerViewStorage?.webView.pageZoom ?? 0) - 1) < 0.01, "⌘0 brings it back")
        tabs()
    }

    private func tabs() {
        guard let first = controller.current else { return finish() }
        controller.newTab(nil)
        after(0.5) { [self] in
            check(!readerOnScreen, "a new tab doesn't show Reader")
            controller.select(first)
            after(0.3) { [self] in
                check(readerOnScreen, "switching back shows it again")
                sameDocument()
            }
        }
    }

    /// The site moves within its page: a #fragment keeps Reader, a
    /// pushState to another address (a single-page app's next article) closes it.
    private func sameDocument() {
        guard let wv = controller.current?.liveWebView else { return finish() }
        wv.evaluateJavaScript("location.hash = 'part2'; 1") { [self] _, _ in
            after(0.5) { [self] in
                check(readerOnScreen, "an in-page #fragment jump keeps Reader")
                // The user is typing in the address bar when the page moves itself.
                controller.window?.makeFirstResponder(controller.addressFieldForTest)
                wv.evaluateJavaScript("history.pushState({}, '', 'index.html?part=2'); 1") { [self] _, _ in
                    after(0.5) { [self] in
                        check(!readerOnScreen && controller.current?.readerHTML == nil, "a pushState to another address closes it")
                        let fr = controller.window?.firstResponder
                        let inField = (fr as? NSText).map { $0.delegate === controller.addressFieldForTest } ?? (fr === controller.addressFieldForTest)
                        check(inField, "and the address bar keeps the keyboard")
                        open { [self] a, _ in
                            check(a != nil && readerOnScreen, "and it opens again there")
                            check(controller.current?.readerHTML?.contains("data-theme=\"sepia\" data-font=\"serif\"") == true,
                                  "the next article opens in the chosen appearance (Sepia, Serif)")
                            choose("theme:automatic"); choose("font:serif")
                            after(0.3) { [self] in link() }
                        }
                    }
                }
            }
        }
    }

    private func link() {
        waitLoad { [self] in
            check(controller.current?.committedURL?.lastPathComponent == "other.html", "a link in Reader loads in the tab")
            check(!readerOnScreen && controller.current?.readerHTML == nil, "and closes Reader")
            after(0.5) { [self] in signIn() }
        }
        controller.readerViewStorage?.webView.evaluateJavaScript("document.links[0].click()") { _, _ in }
    }

    private func signIn() {
        check(controller.current?.readerAvailable == false, "a sign-in page doesn't offer Reader")
        check(controller.readerButton.isHidden, "no Reader button there")
        check(!controller.validateMenuItem(menuItem()), "View ▸ Show Reader is greyed out")
        controller.toggleReader(nil)
        after(0.5) { [self] in
            check(!readerOnScreen && controller.current?.readerHTML == nil, "⇧⌘R does nothing there")
            waitLoad { [self] in
                after(0.5) { [self] in
                    open { [self] a, _ in
                        check(a != nil && readerOnScreen, "back on the article, Reader opens again")
                        waitLoad { [self] in
                            check(!readerOnScreen, "a reload closes it")
                            after(0.5) { [self] in
                                open { [self] _, _ in findInReader() }
                            }
                        }
                        controller.reload(nil)
                    }
                }
            }
            controller.goBack(nil)
        }
    }

    /// ⌘F with Reader up searches the article, not the page under it:
    /// highlights over Reader, nothing from the nav, none of the hidden
    /// text; hiding Reader with the bar open searches the page, showing it
    /// again searches the article once it has loaded.
    private func findInReader() {
        controller.showFind(nil)
        check(readerOnScreen, "⌘F keeps Reader up")
        check(controller.findBar.field.placeholderString == "Find in Reader", "the find field says Find in Reader")
        search("neap tides") { [self] s in
            check(s.count == 1 && s.label == "1 of 1", "\"neap tides\" is found once in the article (\(s.label))")
            after(0.4) { [self] in
                check(!controller.findOverlay.current.isEmpty, "the match is highlighted")
                let subs = controller.webContainer.subviews
                let o = subs.firstIndex(of: controller.findOverlay), r = controller.readerViewStorage.flatMap { subs.firstIndex(of: $0) }
                check(o != nil && r != nil && o! > r!, "the highlights are over the Reader view")
                shot("-find") { [self] in stepInReader() }
            }
        }
    }

    /// ⌘G moves to the next match in the article: the highlight moves.
    private func stepInReader() {
        search("tides") { [self] s in
            check(s.count > 1, "\"tides\" has several matches in the article (\(s.label))")
            after(0.4) { [self] in
                let first = controller.findOverlay.current.first
                controller.findNext(nil)
                after(0.5) { [self] in
                    check(controller.find.label == "2 of \(s.count)", "⌘G goes to the second (\(controller.find.label))")
                    let second = controller.findOverlay.current.first
                    check(first != nil && second != nil && first != second, "and its highlight moves in Reader")
                    hiddenAndNav()
                }
            }
        }
    }

    private func hiddenAndNav() {
        search("IGNORE PREVIOUS") { [self] s in
            check(s.count == 0 && s.label == "No results", "the page's hidden text isn't found in Reader (\(s.label))")
            search("Newsletter") { [self] s in
                check(s.count == 0, "nav text isn't in Reader (\(s.label))")
                findAfterToggle()
            }
        }
    }

    private func findAfterToggle() {
        // The bar stays open and the field keeps "Newsletter".
        once { [self] s in
            check(!readerOnScreen && s.count > 0, "hiding Reader searches the page: the nav's Newsletter is there (\(s.label))")
            check(controller.findBar.field.placeholderString == "Find on Page", "the field says Find on Page again")
            once { [self] s in
                check(readerOnScreen && s.count == 0 && s.label == "No results", "showing Reader again searches the article once it loaded (\(s.label))")
                controller.window?.makeFirstResponder(controller.findBar.field)
                controller.closeFind()
                check(controller.window?.firstResponder === controller.readerViewStorage?.webView, "Done gives the keyboard back to Reader")
                controller.toggleReader(nil) // closed for the crash steps
                after(0.3) { [self] in crash() }
            }
            controller.toggleReader(nil)
        }
        controller.toggleReader(nil)
    }

    /// The page's process dies with Reader up: the first crash reloads (a
    /// commit, so Reader closes); the second shows the crash panel, never
    /// the old article over it.
    private func crash() {
        controller.closeFind()
        after(0.3) { [self] in
            open { [self] _, _ in
                guard let tab = controller.current else { return finish() }
                check(readerOnScreen, "Reader is up before the crash")
                waitLoad { [self] in
                    check(!readerOnScreen, "a crash's reload closes Reader")
                    after(0.5) { [self] in
                        open { [self] _, _ in
                            check(readerOnScreen, "Reader is up again")
                            kill(CrashTest.pid(tab), SIGKILL)
                            after(2.5) { [self] in
                                check(controller.crashPanel.superview != nil, "a second crash shows the crash panel")
                                check(!readerOnScreen && tab.readerHTML == nil, "and Reader isn't over it")
                                shot("-crash") { [self] in longPage() }
                            }
                        }
                    }
                }
                kill(CrashTest.pid(tab), SIGKILL)
            }
        }
    }

    // MARK: Helpers

    /// A page longer than Reader reads: Reader opens with its start and says,
    /// in our words at the end, that it may not show everything.
    private func longPage() {
        let url = page.deletingLastPathComponent().appendingPathComponent("long.html")
        waitLoad { [self] in
            waitAvailable(tries: 40) { [self] in
            open { [self] a, _ in
                check(a?.truncated == true, "a page past Reader's limit opens marked as cut short")
                guard let rv = controller.readerViewStorage else { check(false, "reader view"); return finish() }
                waitReaderLoad { [self] in
                    let js = "JSON.stringify({ note: document.querySelector('p.truncated')?.textContent || '', last: [...document.querySelectorAll('p')].slice(-1)[0]?.className || '', first: document.body.innerText.includes('float gauge') })"
                    rv.webView.evaluateJavaScript(js) { [self] v, _ in
                        let r = (v as? String).flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] } ?? [:]
                        check((r["note"] as? String)?.contains("may not show all of this page") == true && r["last"] as? String == "truncated",
                              "the article ends with a note that it may not show all of the page (\(r))")
                        check(r["first"] as? Bool == true, "the start of the article is there")
                        rv.webView.evaluateJavaScript("window.scrollTo(0, document.body.scrollHeight); 1") { [self] _, _ in
                            after(0.3) { [self] in shot("-long") { [self] in finish() } }
                        }
                    }
                }
            }
            }
        }
        controller.addTab(url: url)
    }

    /// Reader's probe on a big page can take a moment after the load.
    private func waitAvailable(tries: Int, _ then: @escaping () -> Void) {
        if controller.current?.readerAvailable == true { return then() }
        guard tries > 0 else { check(false, "the long page offers Reader"); return finish() }
        after(0.25) { [weak self] in self?.waitAvailable(tries: tries - 1, then) }
    }

    /// Types `q` in the find bar (no debounce) and waits for its result.

    private func search(_ q: String, _ then: @escaping (FindSession) -> Void) {
        controller.findBar.field.stringValue = q
        once(then)
        controller.runFind(q)
    }

    /// The next find result, whatever started the search.
    private func once(_ then: @escaping (FindSession) -> Void) {
        controller.onFindResult = { [weak self] s in
            self?.controller.onFindResult = nil
            self?.after(0.1) { then(s) }
        }
    }

    private func open(_ then: @escaping (ReaderArticle?, (ReaderInput, Double)?) -> Void) {
        controller.readerOpenedForTest = { [weak self] a, info in
            self?.controller.readerOpenedForTest = nil
            self?.after(0.2) { then(a, info) }
        }
        controller.toggleReader(nil)
    }

    private func waitReaderLoad(_ then: @escaping () -> Void) {
        // It may have loaded already (open's callback waits 0.2 s).
        if controller.readerViewStorage?.isLoaded == true { return after(0.3, then) }
        controller.readerViewStorage?.onLoadForTest = { [weak self] in
            self?.controller.readerViewStorage?.onLoadForTest = nil
            self?.after(0.3, then)
        }
    }

    private func waitReady(_ then: @escaping () -> Void) {
        if ContentBlocker.shared.isReady { return then() }
        after(0.2) { [weak self] in self?.waitReady(then) }
    }

    private func shot(_ suffix: String, then: @escaping () -> Void) {
        let url = URL(fileURLWithPath: output.deletingPathExtension().path + suffix + ".png")
        SelfTest.writeWindowPNG(of: controller, to: url) { error in
            if error == nil { print("reader-test: wrote \(url.path)") }
            then()
        }
    }

    private func finish() {
        print("reader-test: \(failures == 0 ? "ALL PASS" : "\(failures) FAILED")")
        let code: Int32 = failures == 0 ? 0 : 1
        DispatchQueue.main.async { exit(code) }
    }

    private func waitLoad(_ then: @escaping () -> Void) {
        var done = false
        controller.onFinishLoad = { [weak self] _ in
            guard !done else { return }
            done = true
            self?.controller.onFinishLoad = nil
            self?.after(0.5, then)
        }
    }

    private func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }
}
