import AppKit
import BrowserCore
import WebKit

/// `ZeroBrowser --selection-test out.png http://127.0.0.1:PORT/index.html`
/// (serve Tests/SelectionPages). Selects text on a page that lies about its
/// selection to its own scripts, then right-clicks it for real:
/// - the menu has "Search DuckDuckGo for “…”" with the real selection, and
///   no system "Search With Google" (WKMenuItemIdentifierSearchWeb);
/// - choosing it opens the search in a new tab in front, right after this one;
/// - a `javascript:` selection and a password field get no search item;
/// - a text field's and a same-site frame's selection are searched;
/// - in a private window a selected address gets "Go to <host>", which opens
///   in a new tab of that private window;
/// - the address bar's menu gets the same item for its own selection;
/// - a page that freezes right after the right-click (hang.html) still
///   gets its menu at once, with no search item, and the item once free.
/// Prints PASS/FAIL per check, exits 0 only if all pass.
final class SelectionSearchTest {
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
        print("selection-test: \(ok ? "PASS" : "FAIL") \(name)")
        if !ok { failures += 1 }
    }

    func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) { [weak self] in
            print("selection-test: FAIL timed out"); self?.failures += 1; self?.finish()
        }
        waitReady { [self] in load(page, in: controller) { [self] in text() } }
    }

    private var hostPort: String { "\(page.host ?? "127.0.0.1"):\(page.port ?? 80)" }
    private var base: String { "http://\(hostPort)" }

    private func ours(_ menu: NSMenu?) -> NSMenuItem? { menu?.items.first { $0.identifier == SelectionSearchMenu.identifier } }
    /// Independent of the code under test: WebKit's identifier, or any
    /// "Search With …" title (AppKit's text menu item has no identifier).
    private func hasSystemSearch(_ menu: NSMenu?) -> Bool {
        menu?.items.contains { $0.identifier == SelectionSearchMenu.webKitSearchIdentifier || $0.title.lowercased().hasPrefix("search with") } ?? false
    }
    private func describe(_ menu: NSMenu?) -> String {
        (menu?.items ?? []).map { i in i.isSeparatorItem ? "—" : "\(i.title) [\(i.identifier?.rawValue ?? i.action.map(NSStringFromSelector) ?? "")]" }.joined(separator: ", ")
    }

    // 1. Page text: the real selection, searched in a new tab in front.
    private func text() {
        rightClick(select: "q", in: controller) { [self] menu in
            print("selection-test: menu: \(describe(menu))")
            check(menu != nil, "a real right-click on selected text opens the page menu")
            check(!hasSystemSearch(menu), "the system's Search With Google is gone")
            let item = ours(menu)
            check(item?.title == "Search DuckDuckGo for “flights to rome”", "ours names the engine and the real selection, not the page's lie (\(item?.title ?? "none"))")
            shoot(".selected", of: controller) { [self] in
                let first = controller.current
                let count = controller.tabs.count
                controller.searchSelection(item)
                let tabs = controller.tabs
                let made = controller.current
                check(tabs.count == count + 1 && made !== first, "choosing it opens a new tab in front (\(tabs.count) tabs)")
                check(tabs.firstIndex { $0 === made } == (tabs.firstIndex { $0 === first } ?? -1) + 1, "right after this tab")
                let u = made?.webView.url
                let q = u.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "q" }?.value }
                check(u?.host == "duckduckgo.com" && q == "flights to rome", "it searches our engine for the selection (\(u?.absoluteString ?? "none"))")
                check(first?.webView.url?.absoluteString == page.absoluteString, "this tab stays on its page")
                if let made, made !== first {
                    made.webView.stopLoading()
                    controller.close(made, remember: false)
                }
                // The item belongs to the tab it was built for: with another
                // tab in front it does nothing.
                let other = controller.makeTab(selecting: true)
                let before = controller.tabs.count
                controller.searchSelection(item)
                check(controller.tabs.count == before && controller.current === other, "an item from another tab's menu does nothing")
                controller.close(other, remember: false)
                if let first { controller.select(first) }
                after(0.5) { [self] in script() }
            }
        }
    }

    // 2. A javascript: selection: no item, and no system one either.
    private func script() {
        rightClick(select: "js", in: controller) { [self] menu in
            check(menu != nil && ours(menu) == nil && !hasSystemSearch(menu), "a javascript: selection gets no search item (\(describe(menu)))")
            field()
        }
    }

    // 3. A text field's selection; a password field's never.
    private func field() {
        rightClick(select: "in", in: controller) { [self] menu in
            check(ours(menu)?.title == "Search DuckDuckGo for “cheap flights”", "a text field's selection is searched (\(ours(menu)?.title ?? "none"))")
            rightClick(select: "pw", in: controller) { [self] menu in
                check(menu != nil && ours(menu) == nil && !hasSystemSearch(menu), "a password field's selection gets no search item (\(describe(menu)))")
                reads(["in": "cheap flights", "pw": "", "dots": "", "spw": ""]) { [self] in frame() }
            }
        }
    }

    /// The selection script itself, on each field selected whole: WebKit
    /// offers no search for a password field, so the menu alone can't show
    /// that the script refuses one (in a shadow root, or drawn as dots).
    private func reads(_ cases: [String: String], then: @escaping () -> Void) {
        guard let (id, want) = cases.sorted(by: { $0.key < $1.key }).first, let wv = controller.current?.liveWebView else { return then() }
        var rest = cases
        rest[id] = nil
        let js = """
        (() => {
          let e = document.getElementById('\(id)') || document.getElementById('host').shadowRoot.getElementById('\(id)');
          e.focus(); e.setSelectionRange(0, e.value.length);
          return e.value.length;
        })()
        """
        wv.evaluateJavaScript(js, in: nil, in: Tab.agentWorld) { [self] result in
            let n = (try? result.get()) as? Int ?? 0
            SelectionSearchMenu.read(wv, frame: nil) { [self] got in
                check(n > 0 && got == want, "the script reads “\(want)” from #\(id) (\(got.map { "“\($0)”" } ?? "nil"))")
                reads(rest, then: then)
            }
        }
    }

    // 4. A same-site frame: read from the frame that was clicked.
    private func frame() {
        rightClick(select: "f", in: controller) { [self] menu in
            check(ours(menu)?.title == "Search DuckDuckGo for “tango in buenos aires”", "a frame's selection is searched (\(ours(menu)?.title ?? "none"))")
            privateWindow()
        }
    }

    // 5. A private window: Go to <host> opens a tab in that window.
    private func privateWindow() {
        let p = BrowserWindowController(initialURL: nil, mode: .private)
        app?.show(p)
        after(0.5) { [self] in
            load(page, in: p) { [self] in
                rightClick(select: "addr", in: p) { [self] menu in
                    let item = ours(menu)
                    check(item?.title == "Go to \(hostPort)", "a selected address gets Go to <host> (\(item?.title ?? "none"))")
                    check(!hasSystemSearch(menu), "no system search in a private window")
                    let count = p.tabs.count
                    let windows = app?.windows.count ?? 0
                    p.searchSelection(item)
                    check(p.tabs.count == count + 1 && p.isPrivate && (app?.windows.count ?? 0) == windows,
                          "it opens in a new tab of the same private window (\(p.tabs.count) tabs)")
                    waitFor({ p.current?.webView.url?.absoluteString == "\(self.base)/other.html" && p.current?.webView.isLoading == false },
                            "the address loads") { [self] in
                        check(p.current?.webView.configuration.websiteDataStore.isPersistent == false, "the new tab is private")
                        shoot(".private", of: p) { [self] in
                            p.window?.close()
                            after(0.5) { [self] in addressBar() }
                        }
                    }
                }
            }
        }
    }

    // 6. The address bar's menu: its own selection.
    private func addressBar() {
        controller.window?.makeKeyAndOrderFront(nil)
        let field = controller.addressFieldForTest
        controller.window?.makeFirstResponder(field)
        guard let editor = field.currentEditor() as? NSTextView else { check(false, "the bar is editing"); return finish() }
        editor.selectAll(nil)
        editor.insertText("hello world", replacementRange: editor.selectedRange())
        editor.selectAll(nil)
        let p = editor.convert(NSPoint(x: 5, y: 5), to: nil)
        let e = NSEvent.mouseEvent(with: .rightMouseDown, location: p, modifierFlags: [], timestamp: 0,
                                   windowNumber: controller.window?.windowNumber ?? 0, context: nil,
                                   eventNumber: 0, clickCount: 1, pressure: 1)
        let menu = e.flatMap { editor.menu(for: $0) }
        print("selection-test: bar menu: \(describe(menu))")
        check(ours(menu)?.title == "Search DuckDuckGo for “hello world”", "the address bar's menu searches its selection (\(ours(menu)?.title ?? "none"))")
        check(menu != nil && !hasSystemSearch(menu), "and has no system Search With Google")
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        let none = e.flatMap { editor.menu(for: $0) }
        check(ours(none) == nil, "no selection, no item")
        busyPage()
    }

    // 7. A page that freezes right after the right-click (hang.html spins
    // 3 s from its contextmenu handler): the menu still opens at once,
    // without waiting for the page, and fails closed (neither our item nor
    // the system's). Once the page is free again the item is back.
    private func busyPage() {
        controller.window?.makeFirstResponder(controller.current?.liveWebView)
        load(URL(string: base + "/hang.html")!, in: controller) { [self] in
            let started = ProcessInfo.processInfo.systemUptime
            rightClick(select: "q", in: controller, onMenu: { [self] menu in
                let ms = Int((ProcessInfo.processInfo.systemUptime - started) * 1000)
                // The page sets its title when the spin ends: not yet.
                let stillBusy = controller.current?.liveWebView?.title != "spun"
                print("selection-test: busy page menu after \(ms) ms: \(describe(menu))")
                check(stillBusy, "the page is still frozen when the menu opens")
                // 0.3 s settle + the selection script + readTimeout (0.5 s), not the 3 s spin.
                check(ms < 1800, "the menu opens without waiting for the frozen page (\(ms) ms)")
                // And it did wait for the read: an early hand-over (no frame
                // info, no system item, a failed read) would skip the timeout.
                let floor = 300 + Int(SelectionSearchMenu.readTimeout * 1000) - 100
                check(ms >= floor, "it waited readTimeout for the read first (\(ms) ≥ \(floor) ms)")
            }) { [self] menu in
                check(menu != nil && ours(menu) == nil, "a frozen page's menu has no search item (fails closed)")
                check(menu != nil && !hasSystemSearch(menu), "and no system Search With Google either")
                waitFor({ [self] in controller.current?.liveWebView?.title == "spun" }, "the page free again") { [self] in
                    rightClick(select: "q", in: controller) { [self] menu in
                        check(ours(menu)?.title == "Search DuckDuckGo for “flights to rome”",
                              "once the page answers again the item is back (\(ours(menu)?.title ?? "none"))")
                        finish()
                    }
                }
            }
        }
    }

    // MARK: helpers

    /// Selects the element's text (from the browser's own world: the page's
    /// getSelection lies), right-clicks it for real, and hands over the
    /// menu WebKit built with ours in it, then closes it.
    /// `onMenu`: called the moment the menu is handed over (before the
    /// 1.5 s it is left open).
    private func rightClick(select id: String, in wc: BrowserWindowController, onMenu: ((NSMenu) -> Void)? = nil,
                            then: @escaping (NSMenu?) -> Void) {
        guard let wv = wc.current?.liveWebView, let window = wc.window else { return then(nil) }
        var done = false
        wc.contextMenuForTest = { [weak self] menu in
            guard !done else { return }
            done = true
            onMenu?(menu)
            var ticks = 0
            let t = Timer(timeInterval: 0.2, repeats: true) { timer in
                menu.cancelTracking()
                ticks += 1
                if ticks >= 5 { timer.invalidate() }
            }
            RunLoop.main.add(t, forMode: .eventTracking)
            RunLoop.main.add(t, forMode: .default)
            self?.after(1.5) { wc.contextMenuForTest = nil; then(menu) }
        }
        after(6) { if !done { done = true; wc.contextMenuForTest = nil; then(nil) } }
        let js = """
        (() => {
          let e = document.getElementById('\(id)'), ox = 0, oy = 0, d = document;
          if (e.tagName === 'IFRAME') {
            const fr = e.getBoundingClientRect(); ox = fr.x; oy = fr.y;
            d = e.contentDocument; e = d.getElementById('t');
          }
          if (e.tagName === 'INPUT') { e.focus(); e.setSelectionRange(0, e.value.length); }
          else {
            if (document.activeElement) document.activeElement.blur();
            const r = d.createRange(); r.selectNodeContents(e);
            const s = d.defaultView.getSelection(); s.removeAllRanges(); s.addRange(r);
          }
          const b = e.getBoundingClientRect();
          return [ox + b.x + b.width / 2, oy + b.y + b.height / 2];
        })()
        """
        wv.evaluateJavaScript(js, in: nil, in: Tab.agentWorld) { [weak self] result in
            guard let xy = try? result.get() as? [Double], xy.count == 2 else { print("selection-test: no element \(id)"); return }
            self?.after(0.3) {
                let loc = wv.convert(NSPoint(x: xy[0], y: wv.isFlipped ? xy[1] : wv.bounds.height - xy[1]), to: nil)
                for type in [NSEvent.EventType.rightMouseDown, .rightMouseUp] {
                    if let e = NSEvent.mouseEvent(with: type, location: loc, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                                  pressure: type == .rightMouseDown ? 1 : 0) {
                        if type == .rightMouseDown { wv.rightMouseDown(with: e) } else { wv.rightMouseUp(with: e) }
                    }
                }
            }
        }
    }

    private func waitReady(_ then: @escaping () -> Void) {
        if ContentBlocker.shared.isReady { return then() }
        after(0.2) { [self] in waitReady(then) }
    }

    private func waitFor(_ cond: @escaping () -> Bool, _ name: String, tries: Int = 50, _ then: @escaping () -> Void) {
        if cond() { return then() }
        if tries == 0 { check(false, "\(name) within 5 s"); return then() }
        after(0.1) { [self] in waitFor(cond, name, tries: tries - 1, then) }
    }

    private func shoot(_ suffix: String, of wc: BrowserWindowController, then: @escaping () -> Void) {
        let url = URL(fileURLWithPath: output.deletingPathExtension().path + suffix + ".png")
        SelfTest.writeWindowPNG(of: wc, to: url) { error in
            if let error { print("selection-test: screenshot failed \(error)") } else { print("selection-test: wrote \(url.path)") }
            then()
        }
    }

    private func load(_ url: URL, in wc: BrowserWindowController, then: @escaping () -> Void) {
        var done = false
        wc.onFinishLoad = { [weak self] _ in
            guard !done else { return }
            done = true
            wc.onFinishLoad = nil
            self?.after(0.8, then)
        }
        wc.open(url, typed: true)
    }

    private func finish() {
        print("selection-test: \(failures == 0 ? "ALL PASS" : "\(failures) FAILED")")
        let code: Int32 = failures == 0 ? 0 : 1
        DispatchQueue.main.async { exit(code) }
    }

    private func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }
}
