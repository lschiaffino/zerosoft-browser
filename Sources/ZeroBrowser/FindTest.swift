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

    init(controller: BrowserWindowController, output: URL, page: URL) {
        self.controller = controller; self.output = output; self.page = page
    }

    private func check(_ ok: Bool, _ name: String) {
        print("find-test: \(ok ? "PASS" : "FAIL") \(name)")
        if !ok { failures += 1 }
    }

    private var wv: WKWebView? { controller.current?.liveWebView }

    /// Through the app's key monitor, like a real keypress (headless runs
    /// have no key window, so posting to the queue would go nowhere).
    private func key(_ chars: String, _ mods: NSEvent.ModifierFlags) {
        guard let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: ProcessInfo.processInfo.systemUptime,
                                       windowNumber: controller.window?.windowNumber ?? 0, context: nil,
                                       characters: chars, charactersIgnoringModifiers: chars, isARepeat: false,
                                       keyCode: chars.lowercased() == "f" ? 3 : 5) else { return }
        if !AppDelegate.handleTabKey(e, in: controller) { print("find-test: key not handled by the monitor") }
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
            check(results.last?.query == "needle", "searched as you typed (\(results.count) searches)")
            check(controller.find.count == 6, "6 visible matches; hidden, template, script, title and across-block text skipped (got \(controller.find.count))")
            check(controller.findBar.countLabel.stringValue == "1 of 6", "label 1 of 6 (got \(controller.findBar.countLabel.stringValue))")
            check(!controller.findOverlay.current.isEmpty, "current match highlighted")
            check(controller.findOverlay.others.count >= 3, "other matches on screen highlighted (\(controller.findOverlay.others.count))")
            let bounds = controller.findOverlay.bounds
            check(controller.findOverlay.current.allSatisfy { bounds.contains($0) }, "highlight inside the page view")
            steps()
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
            print("find-test: info page scroll events \(r["scrolls"] ?? "?") (expected: matches brought into view), focus events \(r["focus"] ?? "?")")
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
                    perf()
                }
            }
        }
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
