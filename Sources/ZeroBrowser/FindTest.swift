import AppKit
import BrowserCore
import WebKit

/// `ZeroBrowser --find-test out.png Tests/FindPages/find.html`: loads a page
/// that records everything a page can observe (keys, selection, DOM
/// mutations, beforematch, focus, highlight registry, style sheets), drives
/// ⌘F / typing / ⌘G / ⇧⌘G / Escape through the real key path and field
/// editor, checks counts, wrap-around, hidden text and highlights, writes a
/// screenshot, then asks the page what it saw. Two controls run after:
/// WebKit's own find, and ⌘F delivered to the web view directly, to show
/// what the page would have learned without our design. Exits 0 only if
/// every check passes.
final class FindTest {
    let controller: BrowserWindowController
    let output: URL
    let page: URL
    private var failures = 0
    private var started = false
    private var hasFocusWhileOpen: Bool?

    init(controller: BrowserWindowController, output: URL, page: URL) {
        self.controller = controller; self.output = output; self.page = page
    }

    private func check(_ ok: Bool, _ name: String) {
        print("find-test: \(ok ? "PASS" : "FAIL") \(name)")
        if !ok { failures += 1 }
    }

    private var wv: WKWebView? { controller.current?.liveWebView }

    /// Like a real keypress: the app's key monitor first; if it doesn't take
    /// the key, the window dispatches it (key equivalents through the view
    /// tree, so the web view and the page get it, then keyDown). Headless
    /// runs have no key window, so posting to the event queue would go
    /// nowhere; this is the same order AppKit uses.
    private func key(_ chars: String, _ mods: NSEvent.ModifierFlags, keyCode: UInt16? = nil) {
        guard let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: ProcessInfo.processInfo.systemUptime,
                                       windowNumber: controller.window?.windowNumber ?? 0, context: nil,
                                       characters: chars, charactersIgnoringModifiers: chars, isARepeat: false,
                                       keyCode: keyCode ?? (chars.lowercased() == "f" ? 3 : 5)) else { return }
        if AppDelegate.handleTabKey(e, in: controller) { return }
        print("find-test: key \(chars) not taken by the monitor; dispatching to the window")
        if controller.window?.performKeyEquivalent(with: e) != true { controller.window?.firstResponder?.keyDown(with: e) }
    }

    private func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }

    func run() {
        guard let html = try? String(contentsOf: page, encoding: .utf8) else { print("find-test: cannot read \(page.path)"); exit(2) }
        controller.onFinishLoad = { [weak self] _ in
            guard let self, !self.started else { return }
            self.started = true
            self.after(0.8) { self.openAndType() }
        }
        controller.current?.load(html: html)
        after(60) { print("find-test: timeout"); exit(3) }
    }

    private func openAndType() {
        controller.window?.makeKeyAndOrderFront(nil)
        controller.window?.makeFirstResponder(wv) // the page has focus, as when you're reading it
        key("f", .command)
        check(controller.isFindOpen, "⌘F opens the find bar")
        let editor = controller.findBar.field.currentEditor() as? NSTextView
        check(editor != nil, "the find field has focus")
        var results: [FindSession] = []
        controller.onFindResult = { results.append($0) }
        for ch in "needle" { editor?.insertText(String(ch), replacementRange: editor?.selectedRange() ?? NSRange()) }
        after(0.8) { [self] in
            check(results.count == 1 && results.last?.query == "needle", "six quick keystrokes ran one search (\(results.count))")
            check(controller.find.count == 6, "6 visible matches; hidden, template, script, title and across-block text skipped (got \(controller.find.count))")
            check(controller.findBar.countLabel.stringValue == "1 of 6", "label 1 of 6 (got \(controller.findBar.countLabel.stringValue))")
            check(!controller.findOverlay.current.isEmpty, "current match highlighted")
            // 3 others on screen, drawn as 4 rects (nee<b>dle</b> is two
            // pieces). The one scrolled out of sight inside the box (was a
            // 5th rect drawn over the box's other text) and the one far below
            // get none.
            check(controller.findOverlay.others.count == 4, "other visible matches highlighted, clipped ones not (\(controller.findOverlay.others.count) rects, expected 4)")
            wv?.evaluateJavaScript("document.hasFocus()") { [self] v, _ in
                hasFocusWhileOpen = v as? Bool
                steps()
            }
        }
    }

    private func steps() {
        // ⌘G four times: 5 of 6 is in the scrollable box, then 6 of 6 is far below.
        for i in 0..<4 { after(0.25 * Double(i)) { self.key("g", .command) } }
        after(1.4) { [self] in
            check(controller.findBar.countLabel.stringValue == "5 of 6", "⌘G steps to 5 of 6 (got \(controller.findBar.countLabel.stringValue))")
            check(!controller.findOverlay.current.isEmpty, "match inside a scrollable box brought into view")
            key("g", .command)
            after(0.6) { [self] in
                check(controller.findBar.countLabel.stringValue == "6 of 6", "6 of 6")
                check(!controller.findOverlay.current.isEmpty, "match far below brought into view")
                key("g", .command)
                after(0.5) { [self] in
                    check(controller.findBar.countLabel.stringValue == "1 of 6", "⌘G wraps to 1 of 6")
                    key("G", [.command, .shift])
                    after(0.5) { [self] in
                        check(controller.findBar.countLabel.stringValue == "6 of 6", "⇧⌘G wraps back to 6 of 6")
                        key("G", [.command, .shift])
                        after(0.6) { self.shot() }
                    }
                }
            }
        }
    }

    private func shot() {
        SelfTest.writeWindowPNG(of: controller, to: output) { [self] error in
            check(error == nil, "screenshot \(output.lastPathComponent)")
            let editor = controller.findBar.field.currentEditor() as? NSTextView
            editor?.selectAll(nil)
            editor?.insertText("zzqx", replacementRange: editor?.selectedRange() ?? NSRange())
            after(0.6) { [self] in
                check(controller.findBar.countLabel.stringValue == "No results", "No results for a missing word")
                check(controller.findOverlay.current.isEmpty && controller.findOverlay.others.isEmpty, "no highlights left")
                editor?.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
                check(!controller.isFindOpen, "Escape closes the bar")
                after(0.5) { self.pageReport() }
            }
        }
    }

    private func pageReport() {
        wv?.evaluateJavaScript("findReport()") { [self] value, _ in
            guard let s = value as? String, let d = s.data(using: .utf8),
                  let r = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else {
                check(false, "page report readable"); return finish()
            }
            print("find-test: page saw \(s)")
            let keys = r["keys"] as? [String] ?? ["?"]
            let sel = r["selection"] as? [String] ?? ["?"]
            check(keys.isEmpty, "page saw no key events for ⌘F / ⌘G / ⇧⌘G (\(keys))")
            check(sel.allSatisfy { $0.isEmpty } && (r["selectionNow"] as? String) == "", "page saw no selection with the query")
            check((r["mutations"] as? Int) == 0, "page saw no DOM mutation (\(r["mutations"] ?? "?"))")
            check((r["beforematch"] as? Int) == 0, "no beforematch event fired")
            check((r["untilFoundStillHidden"] as? Bool) == true, "hidden=until-found content stayed hidden")
            check((r["highlights"] as? Int).map { $0 <= 0 } ?? false, "nothing in the page's CSS highlight registry")
            check((r["sheets"] as? Int) == 1 && (r["adopted"] as? Int).map { $0 <= 0 } ?? false, "no style sheet added")
            check((r["handler"] as? String) == "undefined" && (r["findApi"] as? String) == "undefined",
                  "the find handler and functions don't exist in the page world")
            // Visible by design, reported so the docs stay honest: the scroll
            // that brings a match into view, and focus leaving the page while
            // you type in the bar (as with ⌘L).
            let focus = (r["focus"] as? [String])?.joined(separator: ",") ?? "?"
            print("find-test: info page scroll events \(r["scrolls"] ?? "?"), focus events [\(focus)], document.hasFocus() while the bar is open: \(hasFocusWhileOpen.map(String.init) ?? "?")")
            controls()
        }
    }

    /// What the page would learn without the design: WebKit's built-in find,
    /// and the shortcut delivered to the web view instead of our monitor.
    private func controls() {
        guard let wv else { return finish() }
        wv.evaluateJavaScript("findLog.keys = []; findLog.selection = []; true") { [self] _, _ in
            wv.find("needle", configuration: WKFindConfiguration()) { [self] res in
                after(0.4) { [self] in
                    wv.evaluateJavaScript("findReport()") { [self] value, _ in
                        let s = value as? String ?? ""
                        let leaked = s.lowercased().contains("\"selectionnow\":\"needle\"") || s.lowercased().contains("\"selection\":[\"needle")
                        print("find-test: control WebKit find (matchFound \(res.matchFound)): page \(leaked ? "READ the query from the selection" : "did not see the query") → \(s)")
                        controlKey()
                    }
                }
            }
        }
    }

    private func controlKey() {
        guard let wv, let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: controller.window?.windowNumber ?? 0, context: nil,
                                               characters: "f", charactersIgnoringModifiers: "f", isARepeat: false, keyCode: 3) else { return finish() }
        controller.window?.makeFirstResponder(wv)
        wv.evaluateJavaScript("findLog.keys = []; true") { [self] _, _ in
            _ = wv.performKeyEquivalent(with: e)
            after(0.5) { [self] in
                wv.evaluateJavaScript("JSON.stringify(findLog.keys)") { [self] value, _ in
                    print("find-test: control ⌘F sent to the web view: page saw \(value as? String ?? "?")")
                    scriptCases()
                }
            }
        }
    }

    /// Scripts, Unicode and layouts (Tests/FindPages/scripts.html, next to the main page).
    private func scriptCases() {
        let url = page.deletingLastPathComponent().appendingPathComponent("scripts.html")
        guard let html = try? String(contentsOf: url, encoding: .utf8) else { check(false, "read scripts.html"); return perf() }
        controller.onFinishLoad = { [weak self] _ in
            guard let self else { return }
            self.controller.onFinishLoad = nil
            self.after(0.8) { self.runCases() }
        }
        controller.current?.load(html: html)
    }

    private let cases: [(String, Int, String)] = [
        ("한국", 2, "Korean: 한국 matches 한국 and 한국어, not 하고 or 합격"),
        ("हिंदी", 2, "Hindi with vowel signs"),
        ("ไทย", 2, "Thai with vowel marks"),
        ("née", 2, "decomposed ne\u{301}e and precomposed née"),
        ("alpha omega", 1, "<br> reads as a space"),
        ("alphaomega", 0, "<br> doesn't glue words"),
        ("conversation", 1, "soft hyphen inside a word"),
        ("zerowidth", 1, "zero-width space inside a word"),
        ("shadowword", 1, "text inside an open shadow root"),
        ("istanbul", 1, "Turkish İ folds to i"),
        ("truncword", 1, "inline span with overflow set"),
        ("srword", 0, "screen-reader-only 1px clip box is not a visible match"),
        ("offword", 0, "text pushed off the page (left:-9999px) is not a match"),
        ("anchorword", 1, "anchor for alignment"),
    ]

    private func runCases(_ i: Int = 0) {
        // A Russian layout: ⌘ + the key labeled F types "а".
        if i == 0 {
            controller.closeFind()
            key("а", .command, keyCode: 3)
            check(controller.isFindOpen, "⌘F on a Russian layout still opens find before the page sees it")
        }
        guard i < cases.count else { return staleCases() }
        let (q, n, name) = cases[i]
        controller.onFindResult = { [self] s in
            controller.onFindResult = nil
            after(0.3) { [self] in
                check(s.count == n, "\(name) (\(q) → \(s.count), expected \(n))")
                if q == "truncword" { check(!controller.findOverlay.current.isEmpty, "match in an inline span with overflow is highlighted") }
                runCases(i + 1)
            }
        }
        controller.runFind(q)
    }

    /// Searches `q` and hands the result to `then` (after the highlights arrive).
    private func search(_ q: String, then: @escaping (FindSession) -> Void) {
        controller.onFindResult = { [self] s in
            controller.onFindResult = nil
            after(0.3) { then(s) }
        }
        controller.runFind(q)
    }

    /// The cached page text must follow the page: a shadow component that
    /// re-renders, and text hidden by CSS alone (no DOM mutation).
    private func staleCases() {
        search("shadowword") { [self] _ in
            wv?.evaluateJavaScript("document.getElementById('card').shadowRoot.innerHTML = '<p>now shadowtwo</p>'; true") { [self] _, _ in
                search("shadowtwo") { [self] s in
                    check(s.count == 1, "text a shadow component re-rendered is found (cache follows shadow roots)")
                    search("fadeword") { [self] s in
                        check(s.count == 1, "fadeword visible")
                        wv?.evaluateJavaScript("document.styleSheets[0].insertRule('#fade { opacity: 0 }', 0); true") { [self] _, _ in
                            search("fadeword") { [self] s in
                                check(s.count == 0, "text hidden by a CSS-only change is not matched (\(s.count))")
                                returnRightAfterTyping()
                            }
                        }
                    }
                }
            }
        }
    }

    /// Return within the 120 ms debounce searches the new text at once.
    private func returnRightAfterTyping() {
        controller.findBar.field.stringValue = "anchorword"
        controller.findTextChanged("anchorword")
        var got: FindSession?
        controller.onFindResult = { got = $0 }
        controller.findStep(forward: true)
        after(0.08) { [self] in // still inside the debounce window
            check(got?.query == "anchorword" && got?.count == 1, "Return right after typing searched the new text (\(got?.label ?? "nothing yet"))")
            controller.onFindResult = nil
            after(0.3) { self.alignment() }
        }
    }

    /// The highlight sits on the word even with a 60 px page-styled
    /// scrollbar (scaled by the viewport including the scrollbar).
    private func alignment() {
        after(0.4) { [self] in
            wv?.evaluateJavaScript("anchorRect()") { [self] v, _ in
                let a = (v as? [NSNumber])?.map(\.doubleValue) ?? []
                let h = controller.findOverlay.current.first
                if a.count == 4, let h {
                    let off = max(abs(h.minX - a[0]), abs(h.minY - a[1]), abs(h.width - a[2]))
                    check(off < 2, "highlight aligned with the word despite a styled scrollbar (off by \(String(format: "%.1f", off)) pt)")
                } else {
                    check(false, "highlight aligned with the word (no rect)")
                }
                deepMatch()
            }
        }
    }

    /// A match at the end of a long <pre> inside a short scroll box.
    private func deepMatch() {
        controller.onFindResult = { [self] s in
            controller.onFindResult = nil
            after(0.5) { [self] in
                // Inside the box's frame, not just the view (rects are clipped to the view anyway).
                wv?.evaluateJavaScript("(() => { const r = document.querySelector('.box').getBoundingClientRect(); return [r.left, r.top, r.right, r.bottom]; })()") { [self] v, _ in
                    let b = (v as? [NSNumber])?.map(\.doubleValue) ?? []
                    let inBox = b.count == 4 && controller.findOverlay.current.contains {
                        $0.minX >= b[0] - 1 && $0.minY >= b[1] - 1 && $0.maxX <= b[2] + 1 && $0.maxY <= b[3] + 1
                    }
                    check(s.count == 1 && inBox, "match deep inside a tall element in a scroll box scrolled into the box's view")
                    bodyScroller()
                }
            }
        }
        controller.runFind("deepmatch")
    }

    /// A page whose <body> scrolls (html overflow hidden): window.scrollBy does nothing there.
    private func bodyScroller() {
        let url = page.deletingLastPathComponent().appendingPathComponent("bodyscroll.html")
        guard let html = try? String(contentsOf: url, encoding: .utf8) else { check(false, "read bodyscroll.html"); return perf() }
        controller.onFinishLoad = { [weak self] _ in
            guard let self else { return }
            self.controller.onFinishLoad = nil
            self.after(0.8) {
                self.search("bodymatch") { s in
                    self.check(s.count == 1 && !self.controller.findOverlay.current.isEmpty, "match brought into view when the body is the scroller")
                    self.perf()
                }
            }
        }
        controller.current?.load(html: html)
    }

    /// Search time on the heavy bench page, worst case (a letter, capped at 1000).
    private func perf() {
        started = true
        controller.onFinishLoad = { [weak self] _ in
            guard let self else { return }
            self.controller.onFinishLoad = nil
            self.after(0.8) { self.timeSearch() }
        }
        controller.current?.load(html: BenchPage.html(index: 0))
    }

    private func timeSearch() {
        controller.showFind(nil)
        let t0 = Date()
        controller.onFindResult = { [self] s in
            let ms = Date().timeIntervalSince(t0) * 1000
            print("find-test: bench page search 'e' → \(s.label) in \(Int(ms)) ms")
            check(s.capped && s.count == FindSession.maxMatches, "huge result capped at 1000 (\(s.label))")
            check(ms < 500, "search under 500 ms on the bench page (\(Int(ms)) ms)")
            controller.onFindResult = nil
            controller.closeFind()
            finish()
        }
        controller.runFind("e")
    }

    private func finish() {
        print("find-test: \(failures == 0 ? "ALL PASS" : "\(failures) FAILED")")
        let code: Int32 = failures == 0 ? 0 : 1
        DispatchQueue.main.async { exit(code) }
    }
}
