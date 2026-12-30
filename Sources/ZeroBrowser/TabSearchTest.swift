import AppKit
import BrowserCore
import WebKit

/// `ZeroBrowser --tabsearch-test out.png http://127.0.0.1:PORT/other.html`
/// (serve Tests/PinPages, any page works). Drives Search Tabs (⇧⌘A) across
/// three windows (two normal, one private) and checks: every normal tab is
/// listed and no private one; words match the title or address (not the query
/// string), case and accents aside; the search wakes no sleeping tab; Return
/// on a tab in another window switches there; a closed tab is listed and
/// reopens in place; a private window lists only its own tabs; a title's
/// bidi and control characters never reach the list; Escape and ⇧⌘A close it.
/// Prints PASS/FAIL per check, exits 0 only if all pass.
final class TabSearchTest {
    let controller: BrowserWindowController
    let output: URL
    let page: URL
    private var failures = 0
    private var other: BrowserWindowController?
    private var priv: BrowserWindowController?

    init(controller: BrowserWindowController, output: URL, page: URL) {
        self.controller = controller
        self.output = output
        self.page = page
    }

    private func check(_ ok: Bool, _ name: String) {
        print("tabsearch-test: \(ok ? "PASS" : "FAIL") \(name)")
        if !ok { failures += 1 }
    }

    private func sleeping(_ title: String, _ url: String, in w: BrowserWindowController) {
        w.makeTab(selecting: false, restoring: Tab.Closed(index: w.tabs.count, url: URL(string: url), title: title, state: nil))
    }

    private var app: AppDelegate? { NSApp.delegate as? AppDelegate }

    private func type(_ s: TabSearchOverlay, _ text: String) {
        s.field.stringValue = text
        s.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: s.field))
    }

    private func key(_ s: TabSearchOverlay, _ sel: Selector) {
        _ = s.control(s.field, textView: (s.field.currentEditor() as? NSTextView) ?? NSTextView(), doCommandBy: sel)
    }

    /// Types `text` into `w`'s address bar; returns the "Switch to Tab" titles offered.
    private func typeInBar(_ w: BrowserWindowController, _ text: String) -> [String] {
        let bar = w.addressFieldForTest
        w.window?.makeFirstResponder(bar)
        bar.stringValue = text
        (bar.currentEditor() as? NSTextView)?.string = text
        w.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: bar))
        return w.suggestions.rows.compactMap { if case .tab(let t) = $0 { return t.title } else { return nil } }
    }

    private func opens(_ s: TabSearchOverlay) -> [String] { s.rowsForTest.filter { $0.hasPrefix("open:") }.map { String($0.dropFirst(5)) } }

    func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in
            print("tabsearch-test: FAIL timed out"); self?.failures += 1; self?.finish()
        }
        controller.open(page, typed: true)
        sleeping("Alpha docs", "https://docs.alpha.example/guide", in: controller)
        sleeping("Bravo weather", "https://weather.example/bravo", in: controller)
        sleeping("Café Tortoni", "https://tortoni.example/", in: controller)
        sleeping("Delta news", "https://news.example/delta", in: controller)
        sleeping("Bank login", "https://bank.example/login?session=zq77token", in: controller)
        sleeping("Evil\u{202E}txt.exe\nline", "https://evil.example/", in: controller)

        let b = BrowserWindowController(initialURL: nil)
        app?.show(b)
        sleeping("Echo invoices", "https://billing.example/echo", in: b)
        other = b
        let p = BrowserWindowController(initialURL: nil, mode: .private)
        app?.show(p)
        sleeping("Secret private thing", "https://secret.example/", in: p)
        priv = p
        controller.window?.makeKeyAndOrderFront(nil)
        after(2.0) { [self] in listing() }
    }

    private func listing() {
        guard let b = other, let p = priv else { return finish() }
        controller.searchTabs(nil)
        guard let s = controller.tabSearch, s.isShown else { check(false, "⇧⌘A shows Search Tabs"); return finish() }
        check(controller.window?.firstResponder === s.field.currentEditor(), "the search field has focus")
        let all = opens(s)
        let expected = controller.tabs.count + b.tabs.count
        check(all.count == expected, "every normal window's tabs are listed (\(all.count) of \(expected))")
        check(!all.contains { $0.contains("Secret") }, "a private window's tab is never listed in a normal window")
        check(all.contains("Echo invoices"), "a tab in the other normal window is listed")
        check(all.contains("Evil txt.exe line") && !s.rowsForTest.joined().contains("\u{202E}") && !s.rowsForTest.joined().contains("\n"),
              "a title's bidi override and line break never reach the list (\(all.filter { $0.hasPrefix("Evil") }))")
        // Empty query: the highlight starts on a tab other than this one.
        let row = s.selectedRowForTest
        check(s.rowsForTest.indices.contains(row) && s.rowsForTest[row] != "open:" + (controller.current?.displayTitle ?? ""),
              "the highlight starts off the tab in front")
        let asleep = controller.tabs.filter(\.isSuspended).count

        type(s, "cafe")
        check(opens(s) == ["Café Tortoni"], "\"cafe\" finds Café Tortoni, accents aside (\(opens(s)))")
        type(s, "WEATHER bravo")
        check(opens(s) == ["Bravo weather"], "every word must match, case aside (\(opens(s)))")
        type(s, "docs.alpha")
        check(opens(s) == ["Alpha docs"], "the address matches too (\(opens(s)))")
        type(s, "zq77token")
        check(opens(s).isEmpty && s.rowsForTest.first?.hasPrefix("header:No tabs match") == true,
              "the query string of an address is never matched (\(s.rowsForTest))")
        type(s, "a")
        let first = s.selectedRowForTest
        key(s, #selector(NSResponder.moveDown(_:)))
        check(s.selectedRowForTest == first + 1, "↓ moves the highlight (\(first) → \(s.selectedRowForTest))")
        key(s, #selector(NSResponder.moveUp(_:)))
        check(s.selectedRowForTest == first, "↑ moves it back")
        key(s, #selector(NSResponder.insertTab(_:)))
        check(s.selectedRowForTest == first + 1 && s.isShown && controller.window?.firstResponder === s.field.currentEditor(),
              "Tab moves the highlight and keeps focus in the list")
        key(s, #selector(NSResponder.insertBacktab(_:)))
        check(controller.tabs.filter(\.isSuspended).count == asleep, "searching wakes no sleeping tab")
        // The clear (x) button: the list follows the empty field.
        type(s, "cafe")
        s.field.stringValue = ""
        s.fieldAction()
        check(opens(s).count == all.count, "clearing the field lists every tab again (\(opens(s).count))")
        type(s, "a")
        shoot(suffix: "") { [self] in switching(s, b, p) }
    }

    private func switching(_ s: TabSearchOverlay, _ b: BrowserWindowController, _ p: BrowserWindowController) {
        type(s, "echo")
        key(s, #selector(NSResponder.insertNewline(_:)))
        check(!s.isShown, "Return closes the list")
        check(b.current?.displayTitle == "Echo invoices", "Return switches to the tab in the other window (\(b.current?.displayTitle ?? "none"))")
        controller.window?.makeKeyAndOrderFront(nil)

        // A closed tab is listed and reopens in its place.
        guard let delta = controller.tabs.first(where: { $0.displayTitle == "Delta news" }),
              let place = controller.tabs.firstIndex(where: { $0 === delta }) else { check(false, "Delta tab"); return finish() }
        controller.close(delta)
        controller.searchTabs(nil)
        type(s, "delta")
        check(s.rowsForTest == ["header:Recently Closed", "closed:Delta news"], "a closed tab is listed under Recently Closed (\(s.rowsForTest))")
        key(s, #selector(NSResponder.insertNewline(_:)))
        check(controller.current?.displayTitle == "Delta news" && controller.tabs.firstIndex(where: { $0 === controller.current }) == place,
              "Return reopens it in its place (\(controller.tabs.map(\.displayTitle)))")
        check(controller.window?.firstResponder === controller.current?.liveWebView, "the reopened page has focus")
        controller.searchTabs(nil)
        type(s, "delta")
        check(!s.rowsForTest.contains("closed:Delta news"), "a reopened tab leaves Recently Closed")

        // Escape and ⇧⌘A close it.
        key(s, #selector(NSResponder.cancelOperation(_:)))
        check(!s.isShown, "Escape closes the list")
        controller.searchTabs(nil)
        controller.searchTabs(nil)
        check(!s.isShown, "⇧⌘A again closes the list")
        controller.searchTabs(nil)
        controller.selectTab(digit: 1)
        check(!s.isShown, "switching tabs closes the list")

        // A private window lists only its own tabs.
        p.window?.makeKeyAndOrderFront(nil)
        p.searchTabs(nil)
        guard let ps = p.tabSearch else { check(false, "private Search Tabs"); return finish() }
        let mine = opens(ps)
        check(mine.contains("Secret private thing") && mine.count == p.tabs.count,
              "a private window lists its own tabs (\(mine))")
        check(!mine.contains("Echo invoices") && !mine.contains("Alpha docs"), "and no normal window's")
        type(ps, "alpha")
        check(opens(ps).isEmpty, "a normal tab can't be found from a private window")
        ps.close()

        // A second private window can't see the first one's tabs.
        let p2 = BrowserWindowController(initialURL: nil, mode: .private)
        app?.show(p2)
        p2.searchTabs(nil)
        guard let ps2 = p2.tabSearch else { check(false, "second private Search Tabs"); return finish() }
        type(ps2, "secret")
        check(opens(ps2).isEmpty, "a private window can't find another private window's tab (\(opens(ps2)))")
        ps2.close()

        // Address bar: "Switch to Tab" rows.
        controller.window?.makeKeyAndOrderFront(nil)
        check(typeInBar(controller, "e").isEmpty, "one letter offers no tab")
        let rowsEcho = typeInBar(controller, "echo inv")
        check(rowsEcho.first == "Echo invoices", "typing in the address bar offers the open tab first (\(rowsEcho))")
        shoot(suffix: "-bar") { [self] in addressBar(s, b, p) }
    }

    private func addressBar(_ s: TabSearchOverlay, _ b: BrowserWindowController, _ p: BrowserWindowController) {
        let bar = controller.addressFieldForTest
        let editor = (bar.currentEditor() as? NSTextView) ?? NSTextView()
        b.select(b.tabs[0]) // so switching has something to do
        // select() in another window drops nothing here; this window's rows stay.
        _ = controller.control(bar, textView: editor, doCommandBy: #selector(NSResponder.moveDown(_:)))
        _ = controller.control(bar, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:)))
        check(b.current?.displayTitle == "Echo invoices", "↓ Return on it switches to that tab in its window (\(b.current?.displayTitle ?? "none"))")
        check(controller.addressBarText != "echo inv" && controller.addressBarText.contains("127.0.0.1"),
              "this window's bar shows its own page again, not the typed text (\(controller.addressBarText))")
        check(controller.window?.firstResponder === controller.current?.liveWebView,
              "this window's page has focus after switching to another window's tab")
        check(!typeInBar(controller, "audio test").contains("Audio test, quiet page"), "never the tab the bar belongs to")
        // A tab closed while you type is no longer offered.
        check(typeInBar(controller, "brav") == ["Bravo weather"], "\"brav\" offers Bravo weather")
        if let bravo = controller.tabs.first(where: { $0.displayTitle == "Bravo weather" }) { controller.close(bravo) }
        check(typeInBar(controller, "bravo").isEmpty, "a tab closed during the edit is no longer offered")
        p.window?.makeKeyAndOrderFront(nil)
        check(typeInBar(p, "echo").isEmpty, "a private window's bar offers no normal tab")
        check(typeInBar(p, "secret").contains("Secret private thing"),
              "a private window's bar offers its own tabs")
        p.window?.makeFirstResponder(p.current?.liveWebView)

        // Escape while typing in the address bar puts focus back there.
        controller.window?.makeKeyAndOrderFront(nil)
        controller.window?.makeFirstResponder(controller.addressFieldForTest)
        controller.searchTabs(nil)
        key(s, #selector(NSResponder.cancelOperation(_:)))
        let fr = controller.window?.firstResponder as? NSTextView
        check(fr?.delegate as? NSTextField === controller.addressFieldForTest, "Escape gives focus back to the address bar")
        finish()
    }

    private func finish() {
        print("tabsearch-test: \(failures == 0 ? "ALL PASS" : "\(failures) FAILED")")
        let code: Int32 = failures == 0 ? 0 : 1
        DispatchQueue.main.async { exit(code) }
    }

    private func shoot(suffix: String, then: @escaping () -> Void) {
        let url = URL(fileURLWithPath: output.deletingPathExtension().path + suffix + ".png")
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        SelfTest.writeWindowPNG(of: controller, to: url) { error in
            if let error { print("tabsearch-test: screenshot failed \(error)") } else { print("tabsearch-test: wrote \(url.path)") }
            then()
        }
    }

    private func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }
}
