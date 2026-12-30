import AppKit
import BrowserCore

/// `ZeroBrowser --history-file tmp.json --history-test out.png`: seeds a
/// throwaway history, types into the real address field through its delegate,
/// checks inline completion, the suggestion list, forgetting, and that typing
/// loads nothing; screenshots the list; then picks a page with Return and
/// checks the visit was recorded with its title. Prints PASS/FAIL per check,
/// exits 0 only if all pass.
final class HistoryTest {
    let controller: BrowserWindowController
    let output: URL
    private var failures = 0

    init(controller: BrowserWindowController, output: URL) {
        self.controller = controller
        self.output = output
    }

    private func check(_ ok: Bool, _ name: String) {
        print("history-test: \(ok ? "PASS" : "FAIL") \(name)")
        if !ok { failures += 1 }
    }

    private var field: NSTextField { controller.addressFieldForTest }
    private var editor: NSTextView? { field.currentEditor() as? NSTextView }

    private func type(_ s: String) {
        for ch in s { editor?.insertText(String(ch), replacementRange: editor?.selectedRange() ?? NSRange(location: 0, length: 0)) }
    }

    private var pageRows: [String] {
        controller.suggestions.rows.compactMap { if case .page(let e) = $0 { return e.url } else { return nil } }
    }

    /// Visits made before the history file loads wait outside `history`:
    /// start once it has, so the checks read what they recorded.
    func run() {
        HistoryManager.shared.whenLoaded { [weak self] in self?.runLoaded() }
    }

    private func runLoaded() {
        let mgr = HistoryManager.shared
        mgr.clear(since: nil)
        for _ in 0..<3 { mgr.recordVisit(URL(string: "https://github.com/"), title: "GitHub", typed: true) }
        mgr.recordVisit(URL(string: "https://github.com/swiftlang/swift"), title: "swiftlang/swift: The Swift Programming Language", typed: false)
        mgr.recordVisit(URL(string: "https://gitlab.com/"), title: "GitLab", typed: true)
        mgr.recordVisit(URL(string: "https://news.ycombinator.com/item?id=1"), title: "Show HN: a git client in 500 lines", typed: false)
        mgr.recordVisit(URL(string: "https://example.com/"), title: "Example Domain", typed: true)
        mgr.recordVisit(URL(string: "https://app.test/callback?code=SECRET"), title: "Signed in", typed: false)
        check(mgr.history.entries.keys.contains("https://app.test/callback") && !mgr.history.entries.keys.contains { $0.contains("SECRET") },
              "secret query parameters never enter history")

        let urlBefore = controller.current?.liveWebView?.url
        controller.window?.makeKeyAndOrderFront(nil)
        controller.window?.makeFirstResponder(field)
        check(editor != nil, "address field is editing")
        check(!controller.suggestions.isShown, "focusing the empty bar shows no history")

        type("git")
        check(field.stringValue == "github.com", "inline completion git → github.com (got \(field.stringValue))")
        check(editor?.selectedRange() == NSRange(location: 3, length: 7), "completion is selected so typing replaces it")
        check(controller.suggestions.isShown && pageRows.first == "https://github.com/", "list shows github.com first")
        check(controller.suggestions.rows.last == .search("git"), "last row searches DuckDuckGo for the typed text only")

        editor?.deleteBackward(nil)
        check(field.stringValue == "git", "Delete removes the completion, not a typed letter")
        type("l")
        check(field.stringValue == "gitlab.com", "typing on completes again: gitl → gitlab.com (got \(field.stringValue))")
        editor?.deleteBackward(nil); editor?.deleteBackward(nil)
        check(field.stringValue == "git", "back to git")

        if let gitlab = mgr.history.suggestions(for: "gitlab", now: Date()).first {
            controller.forgetSuggestion(gitlab)
        }
        check(!pageRows.contains("https://gitlab.com/") && mgr.history.entries["https://gitlab.com/"] == nil,
              "forgetting a suggestion removes it from list and history")

        type("h")
        check(field.stringValue == "github.com", "gith → github.com")
        editor?.undoManager?.undo()
        check("github.com".hasPrefix(field.stringValue), "⌘Z after a completion leaves a clean prefix (got \(field.stringValue))")
        field.stringValue = ""
        type("gith")
        editor?.doCommand(by: #selector(NSResponder.moveDown(_:)))
        check(controller.suggestions.selectedRow.map { if case .page(let e) = $0 { return e.url == "https://github.com/" } else { return false } } ?? false,
              "↓ highlights the first suggestion")
        check(field.stringValue == "gith", "with a row highlighted the field shows only the typed text (got \(field.stringValue))")
        check(controller.current?.liveWebView?.url == urlBefore, "typing loaded nothing (no request while typing)")

        SelfTest.writeWindowPNG(of: controller, to: output) { [weak self] error in
            guard let self else { return }
            self.check(error == nil, "screenshot \(self.output.lastPathComponent)")
            self.international()
        }
    }

    /// International names read as written in the list and complete as
    /// typed; a lookalike stays xn-- and never completes "app".
    private func international() {
        let mgr = HistoryManager.shared
        mgr.recordVisit(URL(string: "https://www.xn--mnchen-3ya.de/stadt"), title: "Stadtportal", typed: true)
        mgr.recordVisit(URL(string: "https://xn--pple-43d.com/login"), title: "Sign in", typed: true)
        editor?.doCommand(by: #selector(NSResponder.moveUp(_:)))
        field.stringValue = ""
        controller.window?.makeFirstResponder(field)
        type("münch")
        check(field.stringValue == "münchen.de", "münch → münchen.de (got \(field.stringValue))")
        let details = controller.suggestions.rows.compactMap { if case .page(let e) = $0 { return e.display } else { return nil } }
        check(details.first == "münchen.de/stadt", "the list shows münchen.de/stadt (got \(details.first ?? "nothing"))")
        field.stringValue = ""
        type("app")
        check(field.stringValue == "app", "app doesn't complete to the lookalike (got \(field.stringValue))")
        field.stringValue = ""
        type("xn--pp")
        let spoof = controller.suggestions.rows.compactMap { if case .page(let e) = $0 { return e.display } else { return nil } }
        check(spoof.first == "xn--pple-43d.com/login", "the lookalike is listed as xn-- (got \(spoof.first ?? "nothing"))")
        field.stringValue = ""
        type("münch")
        let shot = URL(fileURLWithPath: output.deletingPathExtension().path + "-idn.png")
        SelfTest.writeWindowPNG(of: controller, to: shot) { [weak self] error in
            guard let self else { return }
            self.check(error == nil, "screenshot \(shot.lastPathComponent)")
            self.pickExample()
        }
    }

    /// Return on a highlighted page opens it and the visit is recorded with
    /// its title and the "typed" mark.
    private func pickExample() {
        editor?.doCommand(by: #selector(NSResponder.moveUp(_:)))
        field.stringValue = ""
        controller.window?.makeFirstResponder(field)
        type("exa")
        check(field.stringValue == "example.com", "exa → example.com")
        let before = HistoryManager.shared.history.entries["https://example.com/"]
        editor?.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        check(!controller.suggestions.isShown, "Return closes the list")
        controller.onFinishLoad = { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self?.finish(before: before) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in self?.finish(before: before) }
    }

    private var finished = false
    private func finish(before: HistoryEntry?) {
        guard !finished else { return }
        finished = true
        let after = HistoryManager.shared.history.entries["https://example.com/"]
        check(controller.current?.liveWebView?.url?.host == "example.com", "Return opened example.com")
        check(after?.visits == (before?.visits ?? 0) + 1 && after?.typed == (before?.typed ?? 0) + 1,
              "visit recorded as typed (visits \(before?.visits ?? 0)→\(after?.visits ?? 0))")
        check(after?.title == "Example Domain", "title recorded")
        // A typed address that only changes the #fragment never starts a load:
        // it must not leave a "typed" mark for the page's next navigation.
        controller.open(URL(string: "https://example.com/#help")!, typed: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            guard let self else { return }
            // A navigation the page starts by script is not a visit.
            self.controller.onFinishLoad = { [weak self] _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self?.end() }
            }
            self.controller.current?.liveWebView?.evaluateJavaScript("location.href = 'https://example.com/?scripted=1'")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in self?.end() }
    }

    private var ended = false
    private func end() {
        guard !ended else { return }
        ended = true
        check(controller.current?.liveWebView?.url?.query == "scripted=1", "script navigation happened")
        check(HistoryManager.shared.history.entries["https://example.com/?scripted=1"] == nil, "script navigation not recorded in history")
        HistoryManager.shared.saveNow(wait: true)
        print("history-test: \(failures == 0 ? "ALL PASS" : "\(failures) FAILED")")
        let code: Int32 = failures == 0 ? 0 : 1
        DispatchQueue.main.async { exit(code) }
    }
}
