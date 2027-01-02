import AppKit
import BrowserCore
import WebKit

/// `ZeroBrowser --pastego-test out.png http://127.0.0.1:PORT/index.html`
/// (serve any test pages folder, e.g. Tests/PinPages). Never touches the
/// real clipboard: the menu reads a private pasteboard.
/// - a real right-click on the (unfocused) address bar opens a menu with
///   "Paste and Go to <host>" right after Paste;
/// - choosing it loads the page, tracking IDs removed, the bar showing it;
/// - text gets "Paste and Search for “…”"; a javascript: or file: clipboard
///   gets no item (Paste stays); user:password@ is never in the title and
///   still stops at the sheet;
/// - when the clipboard can't be read silently the item says just "Paste
///   and Go" and reads the clipboard when chosen;
/// - other text fields keep the window's own field editor.
/// Prints PASS/FAIL per check, exits 0 only if all pass.
final class PasteGoTest {
    let controller: BrowserWindowController
    let output: URL
    let page: URL
    private var failures = 0
    private let pb = NSPasteboard(name: NSPasteboard.Name("zs.pastego-test.\(getpid())"))
    private var field: NSTextField { controller.addressFieldForTest }

    init(controller: BrowserWindowController, output: URL, page: URL) {
        self.controller = controller
        self.output = output
        self.page = page
    }

    private func check(_ ok: Bool, _ name: String) {
        print("pastego-test: \(ok ? "PASS" : "FAIL") \(name)")
        if !ok { failures += 1 }
    }

    func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in
            print("pastego-test: FAIL timed out"); self?.failures += 1; self?.finish()
        }
        PasteAndGoMenu.pasteboardForTest = pb
        PasteAndGoMenu.canPeekForTest = true
        load(page) { [self] in rightClick() }
    }

    private var base: String { "http://\(hostPort)" }
    private var hostPort: String { "\(page.host ?? "127.0.0.1"):\(page.port ?? 80)" }
    private var goTitle: String { "Paste and Go to \(hostPort)" }

    private func setClipboard(_ s: String) {
        pb.clearContents()
        pb.setString(s, forType: .string)
    }

    /// The address field's menu, as its field editor builds it.
    private func fieldMenu() -> NSMenu? {
        controller.window?.makeFirstResponder(field)
        guard let editor = field.currentEditor() as? NSTextView else { return nil }
        let p = editor.convert(NSPoint(x: 5, y: 5), to: nil)
        guard let e = NSEvent.mouseEvent(with: .rightMouseDown, location: p, modifierFlags: [], timestamp: 0,
                                         windowNumber: controller.window?.windowNumber ?? 0, context: nil,
                                         eventNumber: 0, clickCount: 1, pressure: 1) else { return nil }
        return editor.menu(for: e)
    }

    private func ours(_ menu: NSMenu?) -> NSMenuItem? { menu?.items.first { $0.identifier == PasteAndGoMenu.identifier } }

    // 1. A real right-click on the bar while the page has focus.
    private func rightClick() {
        setClipboard("\(base)/other.html?fbclid=abc123&x=1")
        controller.window?.makeFirstResponder(controller.current?.liveWebView)
        var seen: [String] = []
        var open: NSMenu?
        let obs = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { note in
            guard let m = note.object as? NSMenu else { return }
            seen = m.items.map(\.title)
            open = m
        }
        // The menu's tracking loop runs in .eventTracking: close it from there.
        var ticks = 0
        let timer = Timer(timeInterval: 0.2, repeats: true) { t in
            ticks += 1
            if let open { open.cancelTracking() }
            if ticks > 25 { t.invalidate() }
        }
        RunLoop.main.add(timer, forMode: .eventTracking)
        print("pastego-test: right-clicking the bar")
        let p = field.convert(NSPoint(x: field.bounds.midX, y: field.bounds.midY), to: nil)
        if let e = NSEvent.mouseEvent(with: .rightMouseDown, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                      windowNumber: controller.window?.windowNumber ?? 0, context: nil,
                                      eventNumber: 0, clickCount: 1, pressure: 1) {
            field.rightMouseDown(with: e)
        }
        NotificationCenter.default.removeObserver(obs)
        timer.invalidate()
        print("pastego-test: right-click menu: \(seen)")
        let i = seen.firstIndex(of: "Paste"), j = seen.firstIndex(of: goTitle)
        check(i != nil && j == i.map { $0 + 1 }, "a right-click on the unfocused bar: \(goTitle) right after Paste")
        after(0.5) { [self] in go() }
    }

    // 2. Choosing it loads the clean address.
    private func go() {
        let menu = fieldMenu()
        check(field.currentEditor() is AddressFieldEditor, "the address bar edits with its own field editor")
        guard let item = ours(menu) else { check(false, "the menu has Paste and Go"); return search() }
        check(item.title == goTitle && item.isEnabled, "the item names the site (\(item.title))")
        var done = false
        controller.onFinishLoad = { [weak self] _ in
            guard !done, let self else { return }
            done = true
            self.controller.onFinishLoad = nil
            let url = self.controller.current?.url?.absoluteString ?? ""
            self.check(url == "\(self.base)/other.html?x=1", "choosing it opens the page, tracking ID removed (\(url))")
            self.check(self.field.stringValue.contains("other.html?x=1") && !self.field.stringValue.contains("fbclid"),
                       "the bar shows the page's clean address (\(self.field.stringValue))")
            self.check(!(self.controller.window?.firstResponder is AddressFieldEditor), "the page has focus after it loads")
            self.shoot(suffix: ".went") { self.search() }
        }
        menu?.performActionForItem(at: menu!.index(of: item))
    }

    // 3. Text, scripts, local files, user info.
    private func search() {
        setClipboard("flights to rome\nin march")
        let s = ours(fieldMenu())
        check(s?.title == "Paste and Search for “flights to rome in march”", "text: Paste and Search with the query shown (\(s?.title ?? "none"))")
        // A second right-click with another clipboard: its own item only,
        // never the first one's (menus AppKit shares must not keep it).
        setClipboard("the quick brown fox jumps over the lazy dog")
        let again = fieldMenu()
        let items = again?.items.filter { $0.identifier == PasteAndGoMenu.identifier } ?? []
        check(items.count == 1 && items.first?.title == "Paste and Search for “the quick brown fox jumps ove…”",
              "a second menu has only its own item (\(items.map(\.title)))")
        check(items.first?.toolTip == "the quick brown fox jumps over the lazy dog", "a shortened query is whole in the tool tip")
        let shared = NSTextView.defaultMenu?.items.contains { $0.identifier == PasteAndGoMenu.identifier } ?? false
        check(!shared, "the shared text menu never gets the item")
        // A copied link with no plain text.
        pb.clearContents()
        pb.setString("\(base)/other.html", forType: .URL)
        check(ours(fieldMenu())?.title == goTitle, "a clipboard with only a link: Paste and Go to it")
        // A lookalike site is named in the item, as in the link bubble (not chosen: no network).
        setClipboard("https://paypa1.com/login")
        let look = ours(fieldMenu())?.title
        check(look == "Paste and Go to paypa1.com (⚠︎ looks like paypal.com)", "a lookalike site gets the warning in the title (\(look ?? "none"))")
        // Smart substitutions are off in the bar.
        if let ed = field.currentEditor() as? NSTextView {
            check(!ed.isAutomaticDashSubstitutionEnabled && !ed.isAutomaticQuoteSubstitutionEnabled && !ed.isAutomaticTextReplacementEnabled,
                  "no smart dashes, quotes or text replacement in the address bar")
        }
        for bad in ["javascript:alert(document.cookie)", "  JAVA\u{200B}SCRIPT:alert(1)", "file:///etc/passwd", "data:text/html,<b>x</b>"] {
            setClipboard(bad)
            let m = fieldMenu()
            check(ours(m) == nil && m?.items.contains { $0.action == #selector(NSText.paste(_:)) } == true,
                  "\(bad.prefix(18)): no Paste and Go, Paste stays")
        }
        setClipboard("\(base.replacingOccurrences(of: "http://", with: "http://paypal.com:secret@"))/index.html")
        guard let m = fieldMenu(), let u = ours(m) else { check(false, "user info: an item"); return generic() }
        check(u.title == goTitle, "user:password@ never shows in the title (\(u.title))")
        m.performActionForItem(at: m.index(of: u))
        after(0.5) { [self] in
            let sheet = controller.window?.attachedSheet
            check(sheet != nil, "a user:password@ paste still stops at the sheet first")
            if sheet != nil { check(ours(fieldMenu()) == nil, "no item while a sheet is up") }
            if let sheet { controller.window?.endSheet(sheet, returnCode: .alertFirstButtonReturn) }
            after(0.5) { [self] in generic() }
        }
    }

    // 4. Clipboard not readable silently: generic title, read when chosen.
    private func generic() {
        PasteAndGoMenu.canPeekForTest = false
        setClipboard("\(base)/index.html")
        let menu = fieldMenu()
        guard let item = ours(menu) else { check(false, "generic: an item"); return others() }
        check(item.title == "Paste and Go" && item.representedObject == nil, "without a silent read the item just says Paste and Go (\(item.title))")
        pb.clearContents()
        check(ours(fieldMenu()) == nil, "an empty clipboard: no item")
        setClipboard("\(base)/index.html?gclid=9")
        var done = false
        controller.onFinishLoad = { [weak self] _ in
            guard !done, let self else { return }
            done = true
            self.controller.onFinishLoad = nil
            let url = self.controller.current?.url?.absoluteString ?? ""
            self.check(url == "\(self.base)/index.html", "chosen, it reads the clipboard then and opens it (\(url))")
            self.others()
        }
        menu?.performActionForItem(at: menu!.index(of: item))
    }

    // 5. Other fields.
    private func others() {
        PasteAndGoMenu.canPeekForTest = nil
        let other = NSTextField()
        check(controller.windowWillReturnFieldEditor(controller.window!, to: other) == nil, "other fields keep the window's field editor")
        finish()
    }

    private func shoot(suffix: String, then: @escaping () -> Void) {
        let url = URL(fileURLWithPath: output.deletingPathExtension().path + suffix + ".png")
        SelfTest.writeWindowPNG(of: controller, to: url) { error in
            if let error { print("pastego-test: screenshot failed \(error)") } else { print("pastego-test: wrote \(url.path)") }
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
        PasteAndGoMenu.pasteboardForTest = nil
        pb.releaseGlobally()
        print("pastego-test: \(failures == 0 ? "ALL PASS" : "\(failures) FAILED")")
        let code: Int32 = failures == 0 ? 0 : 1
        DispatchQueue.main.async { exit(code) }
    }

    private func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }
}
