import AppKit
import BrowserCore
import WebKit

/// `ZeroBrowser --hidden-file /tmp/h.json --hide-test out.png http://127.0.0.1:PORT/index.html`
/// (serve Tests/HidePages). View ▸ Hide Distracting Items, for real:
/// - the picker lives in its own world (the page can't see `zsHide`) and
///   its layer keeps clicks from the page (a link in a picked card isn't
///   followed, the page counts no click);
/// - a page's synthetic click hides nothing;
/// - real clicks hide an item with an id, a link's card, a second `aside`
///   without id (by position), and a box whose id is `x, body` without
///   hiding the body or anything else;
/// - Esc ends picking;
/// - after a reload the engine hides them (no inline style, and the page
///   setting `display: block` can't bring one back); another page of the
///   site too; another site (localhost) not;
/// - Show N Hidden Items brings them back and deletes the file;
/// - a private window hides from the page but saves nothing;
/// - Clear History clears them.
/// Prints PASS/FAIL per check, exits 0 only if all pass.
final class HideTest {
    let controller: BrowserWindowController
    let output: URL
    let page: URL
    let file: URL?
    private var failures = 0
    private var picked: [[HiddenItems.Step]] = []

    init(controller: BrowserWindowController, output: URL, page: URL, file: URL?) {
        self.controller = controller
        self.output = output
        self.page = page
        self.file = file
    }

    private func check(_ ok: Bool, _ name: String) {
        print("hide-test: \(ok ? "PASS" : "FAIL") \(name)")
        if !ok { failures += 1 }
    }

    private var base: String { "http://\(page.host ?? "127.0.0.1"):\(page.port ?? 80)" }
    private var manager: HiddenItemsManager { .shared }
    private func menuItem(_ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: "", action: action, keyEquivalent: "")
        item.isEnabled = controller.validateMenuItem(item)
        return item
    }

    func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        DispatchQueue.main.asyncAfter(deadline: .now() + 120) { [weak self] in
            print("hide-test: FAIL timed out"); self?.failures += 1; self?.finish()
        }
        waitReady { [self] in load(page, in: controller) { [self] in start() } }
    }

    // 1. Start picking.
    private func start() {
        let item = menuItem(#selector(BrowserWindowController.toggleHidingItems(_:)))
        check(item.isEnabled && item.title == "Hide Distracting Items…", "the View menu offers Hide Distracting Items… (\(item.title))")
        check(!menuItem(#selector(BrowserWindowController.showHiddenItems(_:))).isEnabled, "Show Hidden Items is greyed out with nothing hidden")
        controller.current?.onHiddenItem = { [weak self] p in self?.picked.append(p) }
        controller.toggleHidingItems(nil)
        waitFor({ [self] in controller.current?.isHidingItems == true }, "picking starts") { [self] in
            after(0.5) { [self] in
                check(menuItem(#selector(BrowserWindowController.toggleHidingItems(_:))).title == "Done Hiding Items", "the item then says Done Hiding Items")
                js("typeof window.zsHide") { [self] r in
                    check((r as? String) == "undefined", "the page can't see the picker (typeof zsHide: \(r ?? "nil"))")
                    synthetic()
                }
            }
        }
    }

    // 2. A page's synthetic click hides nothing.
    private func synthetic() {
        center("promo") { [self] p in
            js("synth(\(p.x), \(p.y))") { [self] _ in
                after(0.6) { [self] in
                    display("promo") { [self] d in
                        check(d == "block" && picked.isEmpty && manager.count(for: page) == 0, "a synthetic click from the page hides nothing (\(d))")
                        hover("promo") { [self] in shoot("-picking") { [self] in pickPromo() } }
                    }
                }
            }
        }
    }

    // 3. Real clicks.
    private func pickPromo() {
        click("promo") { [self] in
            waitFor({ [self] in picked.count == 1 }, "the promo is picked") { [self] in
                after(0.4) { [self] in
                    display("promo") { [self] d in
                        check(d == "none", "a real click hides the item at once (\(d))")
                        check(manager.count(for: page) == 1 && HiddenItemsManager.shared.items.selectors(for: page) == ["div#promo"],
                              "its site remembers div#promo (\(HiddenItemsManager.shared.items.selectors(for: page)))")
                        pickCard()
                    }
                }
            }
        }
    }

    private func pickCard() {
        let before = controller.current?.committedURL
        click("lnk") { [self] in
            waitFor({ [self] in picked.count == 2 }, "the card is picked") { [self] in
                after(0.8) { [self] in
                    check(controller.current?.committedURL == before, "a link under the click isn't followed")
                    js("[window.pageClicks, getComputedStyle(document.getElementById('lnk')).display, getComputedStyle(document.querySelector('.card')).display]") { [self] r in
                        let a = r as? [Any]
                        check((a?.first as? NSNumber)?.intValue == 0, "no page element got the click (\(a?.first ?? "nil"))")
                        // A click on inline content (the link) takes its box.
                        check((a?[2] as? String) == "none", "a click on a link hides the card it sits in (\(a?[2] ?? "nil"))")
                        check(manager.items.selectors(for: page).last?.hasSuffix("div.card:nth-of-type(2)") == true,
                              "saved as the card (\(manager.items.selectors(for: page).last ?? ""))")
                        pickAside()
                    }
                }
            }
        }
    }

    private func pickAside() {
        click(selector: "aside.ad") { [self] in
            waitFor({ [self] in picked.count == 3 }, "the second aside is picked") { [self] in
                let sels = manager.items.selectors(for: page)
                check(sels.contains { $0 == "body > div:nth-of-type(1) > aside.sticky.ad:nth-of-type(2)" }, "an item without id is kept by class and position (\(sels.last ?? ""))")
                pickHostile()
            }
        }
    }

    private func pickHostile() {
        click(selector: "[id=\"x, body\"]") { [self] in
            waitFor({ [self] in picked.count == 4 }, "the hostile box is picked") { [self] in
                let sels = manager.items.selectors(for: page)
                check(sels.last == "div#x\\2c \\20 body", "a hostile id is escaped, not a selector list (\(sels.last ?? ""))")
                check(sels.allSatisfy { !$0.contains(",") }, "no saved selector has a comma")
                loose()
            }
        }
    }

    private func loose() {
        click(selector: ".loose") { [self] in
            after(0.8) { [self] in
                js("getComputedStyle(document.querySelector('.loose')).display") { [self] d in
                    check(picked.count == 4 && (d as? String) == "block" && manager.count(for: page) == 4,
                          "a banner outside body (no anchored selector) isn't picked (\(d ?? "nil"), \(picked.count))")
                    escape()
                }
            }
        }
    }

    // 4. Esc ends picking.
    private func escape() {
        guard let wv = controller.current?.liveWebView, let window = controller.window,
              let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                       windowNumber: window.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                                       isARepeat: false, keyCode: 53) else { return finish() }
        window.makeFirstResponder(wv)
        wv.keyDown(with: e)
        waitFor({ [self] in controller.current?.isHidingItems == false }, "Esc ends picking") { [self] in
            display("keep") { [self] d in
                check(d == "block", "the heading stays (\(d))")
                js("getComputedStyle(document.body).display") { [self] b in
                    check((b as? String) == "block", "the body stays (\(b ?? "nil"))")
                    reload()
                }
            }
        }
    }

    // 5. The engine hides them after a reload, on the site's other pages,
    // never on another site.
    private func reload() {
        load(page, in: controller) { [self] in
            js("[getComputedStyle(document.getElementById('promo')).display, document.getElementById('promo').style.display, getComputedStyle(document.querySelector('aside.ad')).display, getComputedStyle(document.querySelector('aside.first')).display, getComputedStyle(document.getElementById('text')).display]") { [self] r in
                let a = (r as? [Any])?.compactMap { $0 as? String } ?? []
                check(a.count == 5 && a[0] == "none" && a[1] == "", "after a reload the engine hides the promo, no inline style (\(a))")
                check(a.count == 5 && a[2] == "none" && a[3] == "block" && a[4] != "none", "the second aside is hidden, the first and the text stay")
                js("document.getElementById('promo').style.setProperty('display', 'block', 'important'); getComputedStyle(document.getElementById('promo')).display") { [self] d in
                    check((d as? String) == "none", "the page can't show it again (\(d ?? "nil"))")
                    shoot("-hidden") { [self] in otherPages() }
                }
            }
        }
    }

    private func otherPages() {
        load(URL(string: base + "/other.html")!, in: controller) { [self] in
            display("promo") { [self] d in
                check(d == "none", "another page of the site hides it too (\(d))")
                let other = URL(string: "http://localhost:\(page.port ?? 80)/other.html")!
                load(other, in: controller) { [self] in
                    display("promo") { [self] d in
                        check(d == "block", "another site (localhost) doesn't (\(d))")
                        load(page, in: controller) { [self] in showAll() }
                    }
                }
            }
        }
    }

    // 6. Show Hidden Items.
    private func showAll() {
        manager.flush()
        check(file.map { FileManager.default.fileExists(atPath: $0.path) } ?? false, "the items are saved in the test file")
        if let file, let attrs = try? FileManager.default.attributesOfItem(atPath: file.path) {
            check((attrs[.posixPermissions] as? NSNumber)?.intValue == 0o600, "the file is 0600")
        }
        let item = menuItem(#selector(BrowserWindowController.showHiddenItems(_:)))
        check(item.isEnabled && item.title == "Show 4 Hidden Items", "the View menu says Show 4 Hidden Items (\(item.title))")
        var reloaded = false
        controller.onFinishLoad = { _ in reloaded = true }
        controller.showHiddenItems(nil)
        waitFor({ reloaded }, "the page reloads") { [self] in
            controller.onFinishLoad = nil
            after(0.5) { [self] in
                display("promo") { [self] d in
                    check(d == "block" && manager.count(for: page) == 0, "Show Hidden Items brings them back (\(d))")
                    manager.flush()
                    check(!(file.map { FileManager.default.fileExists(atPath: $0.path) } ?? true), "and the file is gone")
                    privateWindow()
                }
            }
        }
    }

    // 7. Private: hidden from the page, nothing saved.
    private func privateWindow() {
        let pw = BrowserWindowController(initialURL: nil, mode: .private)
        (NSApp.delegate as? AppDelegate)?.windows.append(pw)
        pw.showWindow(nil)
        load(page, in: pw) { [self] in
            var got = 0
            pw.current?.onHiddenItem = { _ in got += 1 }
            pw.toggleHidingItems(nil)
            waitFor({ pw.current?.isHidingItems == true }, "private picking starts") { [self] in
                after(0.5) { [self] in
                    click("promo", in: pw) { [self] in
                        waitFor({ got == 1 }, "private pick") { [self] in
                            after(0.4) { [self] in
                                display("promo", in: pw) { [self] d in
                                    manager.flush()
                                    check(d == "none" && manager.count(for: page) == 0 && !(file.map { FileManager.default.fileExists(atPath: $0.path) } ?? true),
                                          "a private window hides it from the page and saves nothing (\(d))")
                                    pw.toggleHidingItems(nil)
                                    pw.window?.close()
                                    clearHistory()
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // 8. Clear History clears them.
    private func clearHistory() {
        _ = manager.hide([HiddenItems.Step(tag: "div", id: "promo")], on: page)
        check(manager.count(for: page) == 1, "an item to clear")
        HistoryManager.shared.clear(since: nil)
        check(manager.count(for: page) == 0, "Clear History clears the hidden items")
        finish()
    }

    // MARK: Helpers

    private func js(_ js: String, in wc: BrowserWindowController? = nil, _ then: @escaping (Any?) -> Void) {
        guard let wv = (wc ?? controller).current?.liveWebView else { return then(nil) }
        wv.evaluateJavaScript(js) { r, e in
            if let e { print("hide-test: js error \(e)") }
            then(r)
        }
    }

    private func display(_ id: String, in wc: BrowserWindowController? = nil, _ then: @escaping (String) -> Void) {
        js("getComputedStyle(document.getElementById('\(id)')).display", in: wc) { then(($0 as? String) ?? "nil") }
    }

    private func center(_ id: String, in wc: BrowserWindowController? = nil, _ then: @escaping (CGPoint) -> Void) {
        centerOf("document.getElementById('\(id)')", in: wc, then)
    }

    private func centerOf(_ expr: String, in wc: BrowserWindowController? = nil, _ then: @escaping (CGPoint) -> Void) {
        js("(() => { const r = \(expr).getBoundingClientRect(); return [r.x + r.width / 2, r.y + r.height / 2]; })()", in: wc) { r in
            let p = (r as? [Double]) ?? [0, 0]
            then(CGPoint(x: p[0], y: p[1]))
        }
    }

    private func send(_ types: [NSEvent.EventType], at p: CGPoint, in wc: BrowserWindowController) {
        guard let wv = wc.current?.liveWebView, let window = wc.window else { return }
        let inView = NSPoint(x: p.x, y: wv.isFlipped ? p.y : wv.bounds.height - p.y)
        let loc = wv.convert(inView, to: nil)
        for type in types {
            if let e = NSEvent.mouseEvent(with: type, location: loc, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                          windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: type == .mouseMoved ? 0 : 1,
                                          pressure: type == .leftMouseDown ? 1 : 0) {
                switch type {
                case .leftMouseDown: wv.mouseDown(with: e)
                case .leftMouseUp: wv.mouseUp(with: e)
                default: wv.mouseMoved(with: e)
                }
            }
        }
    }

    private func click(_ id: String, in wc: BrowserWindowController? = nil, then: @escaping () -> Void) {
        let w = wc ?? controller
        center(id, in: w) { [self] p in send([.mouseMoved, .leftMouseDown, .leftMouseUp], at: p, in: w); then() }
    }

    private func click(selector: String, then: @escaping () -> Void) {
        let quoted = String(data: try! JSONSerialization.data(withJSONObject: [selector]), encoding: .utf8)!
        centerOf("document.querySelector(\(quoted)[0])") { [self] p in send([.mouseMoved, .leftMouseDown, .leftMouseUp], at: p, in: controller); then() }
    }

    private func hover(_ id: String, then: @escaping () -> Void) {
        center(id) { [self] p in send([.mouseMoved], at: p, in: controller); after(0.4, then) }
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

    private func shoot(_ suffix: String, then: @escaping () -> Void) {
        let url = URL(fileURLWithPath: output.deletingPathExtension().path + suffix + ".png")
        SelfTest.writeWindowPNG(of: controller, to: url) { error in
            if let error { print("hide-test: screenshot failed \(error)") } else { print("hide-test: wrote \(url.path)") }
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
        print("hide-test: \(failures == 0 ? "ALL PASS" : "\(failures) FAILED")")
        let code: Int32 = failures == 0 ? 0 : 1
        DispatchQueue.main.async { exit(code) }
    }

    private func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }
}
