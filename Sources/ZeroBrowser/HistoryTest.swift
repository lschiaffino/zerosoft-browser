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

    func run() {
        let mgr = HistoryManager.shared
        mgr.clear(since: nil)
        for _ in 0..<3 { mgr.recordVisit(URL(string: "https://github.com/"), title: "GitHub", typed: true) }
        mgr.recordVisit(URL(string: "https://github.com/swiftlang/swift"), title: "swiftlang/swift: The Swift Programming Language", typed: false)
        mgr.recordVisit(URL(string: "https://gitlab.com/"), title: "GitLab", typed: false)
        mgr.recordVisit(URL(string: "https://news.ycombinator.com/item?id=1"), title: "Show HN: a git client in 500 lines", typed: false)
        mgr.recordVisit(URL(string: "https://example.com/"), title: "Example Domain", typed: false)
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

        editor?.doCommand(by: #selector(NSResponder.moveDown(_:)))
        check(controller.suggestions.selectedRow.map { if case .page(let e) = $0 { return e.url == "https://github.com/" } else { return false } } ?? false,
              "↓ highlights the first suggestion")
        check(controller.current?.liveWebView?.url == urlBefore, "typing loaded nothing (no request while typing)")

        SelfTest.writeWindowPNG(of: controller, to: output) { [weak self] error in
            guard let self else { return }
            self.check(error == nil, "screenshot \(self.output.lastPathComponent)")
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
        HistoryManager.shared.saveNow()
        print("history-test: \(failures == 0 ? "ALL PASS" : "\(failures) FAILED")")
        let code: Int32 = failures == 0 ? 0 : 1
        DispatchQueue.main.async { exit(code) }
    }
}
