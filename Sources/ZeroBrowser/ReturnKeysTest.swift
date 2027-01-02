import AppKit
import BrowserCore
import WebKit

/// `ZeroBrowser --returnkeys-test out.png http://127.0.0.1:PORT/links.html`
/// (serve Tests/PinPages). Types an address in the bar and presses Return
/// with modifiers, as real key events through the window:
/// - ⌘Return: a new tab right after this one, behind it, loading the
///   address with its tracking IDs removed; this tab and its bar unchanged;
/// - ⇧⌘Return and ⌥Return: a new tab in front;
/// - ⇧Return: a new window; from a private window, a private one;
/// - ⌃Return: this tab, as plain Return; on a bare name, www.<name>.com;
/// - ⌘Return on a `user:password@` address: the tab comes to the front
///   and asks first.
/// Prints PASS/FAIL per check, exits 0 only if all pass.
final class ReturnKeysTest {
    let controller: BrowserWindowController
    let output: URL
    let page: URL
    private var failures = 0
    private var app: AppDelegate? { NSApp.delegate as? AppDelegate }

    init(controller: BrowserWindowController, output: URL, page: URL) {
        self.controller = controller
        self.output = output
        self.page = page
    }

    private func check(_ ok: Bool, _ name: String) {
        print("returnkeys-test: \(ok ? "PASS" : "FAIL") \(name)")
        if !ok { failures += 1 }
    }

    func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) { [weak self] in
            print("returnkeys-test: FAIL timed out"); self?.failures += 1; self?.finish()
        }
        load(page) { [self] in commandReturn() }
    }

    private var base: String { "http://\(page.host ?? "127.0.0.1"):\(page.port ?? 80)" }

    /// Types `text` into `w`'s bar and presses Return with `flags`.
    private func type(_ text: String, _ flags: NSEvent.ModifierFlags, in w: BrowserWindowController? = nil) {
        let w = w ?? controller
        let field = w.addressFieldForTest
        w.window?.makeFirstResponder(field)
        guard let editor = field.currentEditor() as? NSTextView else { return check(false, "the bar is editing") }
        editor.selectAll(nil)
        editor.insertText(text, replacementRange: editor.selectedRange())
        guard let win = w.window, let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                                       windowNumber: win.windowNumber, context: nil, characters: "\r",
                                                       charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36) else { return }
        win.sendEvent(e)
    }

    private func waitFor(_ cond: @escaping () -> Bool, _ name: String, tries: Int = 50, _ then: @escaping () -> Void) {
        if cond() { return then() }
        if tries == 0 { check(false, "\(name) within 5 s"); return then() }
        after(0.1) { [self] in waitFor(cond, name, tries: tries - 1, then) }
    }

    // 1. ⌘Return: behind, right after this tab.
    private func commandReturn() {
        let first = controller.current
        let firstURL = first?.url
        type("\(base)/other.html?fbclid=abc&x=1", .command)
        let tabs = controller.tabs
        check(tabs.count == 2 && controller.current === first, "⌘Return: a new tab, this one stays in front (\(tabs.count) tabs)")
        check(tabs.firstIndex { $0 === first } == 0 && tabs.count == 2, "the new tab is right after this one")
        check(controller.addressFieldForTest.stringValue == firstURL?.absoluteString, "this tab's bar shows its own page again (\(controller.addressFieldForTest.stringValue))")
        check(first?.url == firstURL, "this tab didn't navigate")
        let bg = tabs.count == 2 ? tabs[1] : nil
        waitFor({ bg?.url?.absoluteString == "\(self.base)/other.html?x=1" && bg?.liveWebView?.isLoading == false },
                "the tab behind loads the address, tracking ID removed (\(bg?.url?.absoluteString ?? "none"))") { [self] in
            check(bg?.url?.absoluteString == "\(base)/other.html?x=1", "the tab behind loaded the clean address")
            shoot(".behind") { [self] in shiftCommand() }
        }
    }

    // 2. ⇧⌘Return and ⌥Return: in front.
    private func shiftCommand() {
        let before = controller.tabs.count
        let first = controller.current
        type("\(base)/links.html?y=2", [.command, .shift])
        check(controller.tabs.count == before + 1 && controller.current !== first, "⇧⌘Return: a new tab in front")
        check(controller.current?.webView.url?.absoluteString.hasSuffix("links.html?y=2") == true || controller.current?.liveWebView?.isLoading == true,
              "it loads the address")
        let t2 = controller.current
        type("\(base)/other.html?z=3", .option)
        check(controller.tabs.count == before + 2 && controller.current !== t2, "⌥Return: a new tab in front")
        waitFor({ self.controller.current?.url?.absoluteString.hasSuffix("other.html?z=3") == true }, "⌥Return's tab loads") { [self] in
            after(0.3) { [self] in controlReturn() }
        }
    }

    // 3. ⌃Return: plain Return, this tab.
    private func controlReturn() {
        let before = controller.tabs.count
        let tab = controller.current
        type("\(base)/links.html?plain=1", .control)
        check(controller.tabs.count == before && controller.current === tab, "⌃Return: this tab, no new one")
        waitFor({ tab?.url?.absoluteString.hasSuffix("links.html?plain=1") == true }, "⌃Return loads in this tab") { [self] in
            controlDotCom()
        }
    }

    // ⌃Return on a bare name: www.<name>.com in this tab (stopped at once:
    // only the address asked for is checked).
    private func controlDotCom() {
        let before = controller.tabs.count
        let tab = controller.current
        type("example", .control)
        let asked = tab?.webView.url?.absoluteString
        tab?.webView.stopLoading()
        check(controller.tabs.count == before && asked == "https://www.example.com/", "⌃Return on a bare name opens www.<name>.com in this tab (\(asked ?? "nil"))")
        // A plain Return on the same word searches instead.
        type("example", [])
        let plain = tab?.webView.url
        tab?.webView.stopLoading()
        check(plain?.host == "duckduckgo.com", "plain Return on the same word still searches (\(plain?.absoluteString ?? "nil"))")
        // Cold review: an inline completion. While still selected after
        // what was typed, ⌃Return uses the typed part; once accepted (→),
        // the bar's text, which has a dot, so a plain Return to it.
        let field = controller.addressFieldForTest
        controller.window?.makeFirstResponder(field)
        if let editor = field.currentEditor() as? NSTextView {
            editor.selectAll(nil)
            editor.insertText("exam", replacementRange: editor.selectedRange())
            editor.string = "example.org/"
            editor.setSelectedRange(NSRange(location: 4, length: 8))
            check(controller.barTextWithoutCompletion(editor) == "exam", "a live inline completion is left out (\(controller.barTextWithoutCompletion(editor)))")
            editor.setSelectedRange(NSRange(location: 12, length: 0))
            check(controller.barTextWithoutCompletion(editor) == "example.org/", "an accepted completion is the text itself")
            if let win = controller.window, let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .control, timestamp: ProcessInfo.processInfo.systemUptime,
                                                                  windowNumber: win.windowNumber, context: nil, characters: "\r",
                                                                  charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36) {
                win.sendEvent(e)
            }
            let accepted = tab?.webView.url
            tab?.webView.stopLoading()
            check(accepted?.host == "example.org", "⌃Return after accepting a completion opens what the bar shows (\(accepted?.absoluteString ?? "nil"))")
        }
        load(URL(string: "\(base)/links.html")!) { [self] in controlO() }
    }

    // ⌃O (Emacs' insertNewlineIgnoringFieldEditor:) is not a Return.
    private func controlO() {
        let before = controller.tabs.count
        let tab = controller.current
        let url = tab?.url
        let field = controller.addressFieldForTest
        controller.window?.makeFirstResponder(field)
        if let editor = field.currentEditor() as? NSTextView {
            editor.selectAll(nil)
            editor.insertText("\(base)/other.html?ctrlo=1", replacementRange: editor.selectedRange())
        }
        if let win = controller.window, let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .control, timestamp: ProcessInfo.processInfo.systemUptime,
                                                              windowNumber: win.windowNumber, context: nil, characters: "\u{0F}",
                                                              charactersIgnoringModifiers: "o", isARepeat: false, keyCode: 31) {
            win.sendEvent(e)
        }
        after(0.8) { [self] in
            check(controller.tabs.count == before && tab?.url == url, "⌃O opens nothing (\(tab?.url?.absoluteString ?? "nil"))")
            // Leave the bar as Escape does.
            controller.window?.makeFirstResponder(controller.current?.liveWebView)
            shiftReturn()
        }
    }

    // 4. ⇧Return: a new window, same mode.
    private func shiftReturn() {
        let windows = app?.windows.count ?? 0
        type("\(base)/other.html?w=1", .shift)
        after(0.5) { [self] in
            let all = app?.windows ?? []
            let made = all.last
            check(all.count == windows + 1 && made !== controller && made?.isPrivate == false, "⇧Return: a new normal window (\(all.count) windows)")
            waitFor({ made?.current?.url?.absoluteString.hasSuffix("other.html?w=1") == true }, "the new window loads the address") { [self] in
                made?.window?.close()
                after(0.5) { [self] in privateShiftReturn() }
            }
        }
    }

    private func privateShiftReturn() {
        let p = BrowserWindowController(initialURL: nil, mode: .private)
        app?.show(p)
        after(0.5) { [self] in
            let windows = app?.windows.count ?? 0
            type("\(base)/other.html?p=1", .shift, in: p)
            after(0.5) { [self] in
                let made = app?.windows.last
                check((app?.windows.count ?? 0) == windows + 1 && made !== p && made?.isPrivate == true, "⇧Return in a private window: a new private window")
                // ⌘Return in a private window: the tab stays in it.
                let tabs = p.tabs.count
                type("\(base)/links.html?pt=1", .command, in: p)
                check(p.tabs.count == tabs + 1 && p.isPrivate, "⌘Return in a private window: a new tab in the same private window")
                made?.window?.close()
                p.window?.close()
                after(0.5) { [self] in userInfo() }
            }
        }
    }

    // 5. ⌘Return on a user:password@ address asks in front.
    private func userInfo() {
        controller.window?.makeKeyAndOrderFront(nil)
        let before = controller.tabs.count
        let first = controller.current
        type(base.replacingOccurrences(of: "http://", with: "http://paypal.com:secret@") + "/other.html", .command)
        after(0.5) { [self] in
            check(controller.tabs.count == before + 1 && controller.current !== first, "⌘Return on user:password@: the new tab comes to the front")
            let sheet = controller.window?.attachedSheet
            check(sheet != nil, "and asks before anything loads")
            let wv = controller.current?.liveWebView
            check(wv?.url == nil && wv?.isLoading != true, "nothing loads before the answer (\(wv?.url?.absoluteString ?? "nil"))")
            if let sheet { controller.window?.endSheet(sheet, returnCode: .alertFirstButtonReturn) }
            after(0.5) { [self] in finish() }
        }
    }

    private func shoot(_ suffix: String, then: @escaping () -> Void) {
        let url = URL(fileURLWithPath: output.deletingPathExtension().path + suffix + ".png")
        SelfTest.writeWindowPNG(of: controller, to: url) { error in
            if let error { print("returnkeys-test: screenshot failed \(error)") } else { print("returnkeys-test: wrote \(url.path)") }
            then()
        }
    }

    private func load(_ url: URL, then: @escaping () -> Void) {
        var done = false
        controller.onFinishLoad = { [weak self] _ in
            guard !done else { return }
            done = true
            self?.controller.onFinishLoad = nil
            self?.after(0.3, then)
        }
        controller.open(url, typed: true)
    }

    private func finish() {
        print("returnkeys-test: \(failures == 0 ? "ALL PASS" : "\(failures) FAILED")")
        let code: Int32 = failures == 0 ? 0 : 1
        DispatchQueue.main.async { exit(code) }
    }

    private func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }
}
