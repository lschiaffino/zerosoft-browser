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
/// - the page background's right-click menu offers it after Reload (a
///   link's doesn't) and starts picking;
/// - Undo: a page's synthetic Cmd-Z undoes nothing; Cmd-Z, then the Undo
///   button, bring back the last two picks (page and engine), and they can
///   be picked again; in a private window too; a click on the Done button
///   ends picking and picks nothing under the banner;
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
        contextMenus()
    }

    // 1b. The page's right-click menu: not on a link; after Reload on the
    // page's background, and it starts picking.
    private func contextMenus() {
        let id = BrowserWindowController.hideItemsMenuIdentifier
        rightClick(atElement: "lnk") { [self] menu in
            check(menu != nil && !(menu?.items.contains { $0.identifier == id } ?? true),
                  "a link's menu has no Hide Distracting Items (\(menu?.items.map(\.title) ?? []))")
            guard let wv = controller.current?.liveWebView else { return finish() }
            // The page's background, right of the heading.
            rightClick(at: CGPoint(x: wv.bounds.width - 30, y: 30)) { [self] menu in
                let items = menu?.items ?? []
                let i = items.firstIndex { $0.identifier == id }
                let afterReload = i.map { $0 > 0 && items[$0 - 1].identifier == BrowserWindowController.reloadItemIdentifier } ?? false
                check(afterReload && i.map { items[$0].title } == "Hide Distracting Items…",
                      "the page's menu offers Hide Distracting Items… after Reload (\(items.map(\.title)))")
                guard let i, let action = items[i].action else { return finish() }
                NSApp.sendAction(action, to: items[i].target, from: items[i])
                startedPicking()
            }
        }
    }

    private func startedPicking() {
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
                undoSynthetic()
            }
        }
    }

    private func loose() {
        click(selector: ".loose") { [self] in
            after(0.8) { [self] in
                js("getComputedStyle(document.querySelector('.loose')).display") { [self] d in
                    check(picked.count == 6 && (d as? String) == "block" && manager.count(for: page) == 4,
                          "a banner outside body (no anchored selector) isn't picked (\(d ?? "nil"), \(picked.count))")
                    escape()
                }
            }
        }
    }

    // 3b. Undo, one item at a time, never from the page.
    private func undoSynthetic() {
        js("window.dispatchEvent(new KeyboardEvent('keydown', { key: 'z', metaKey: true, bubbles: true })); 1") { [self] _ in
            after(0.6) { [self] in
                check(manager.count(for: page) == 4, "a page's synthetic Cmd-Z undoes nothing (\(manager.count(for: page)))")
                hideJS("return zsHide.undoShown()") { [self] r in
                    check((r as? Bool) == true, "the banner shows Undo after a pick")
                    // The page can reach the layer: making it invisible (to
                    // trick a click onto Undo) doesn't stick.
                    js("const h = document.documentElement.lastElementChild; h.style.setProperty('opacity', '0', 'important'); h.localName") { [self] _ in
                        after(0.3) { [self] in
                            js("getComputedStyle(document.documentElement.lastElementChild).opacity") { [self] o in
                                check((o as? String) == "1", "a page restyling the picker's layer gets it put back (opacity \(o ?? "nil"))")
                                shoot("-undo") { [self] in undoKey() }
                            }
                        }
                    }
                }
            }
        }
    }

    private func undoKey() {
        guard let wv = controller.current?.liveWebView, let window = controller.window,
              let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command], timestamp: ProcessInfo.processInfo.systemUptime,
                                       windowNumber: window.windowNumber, context: nil, characters: "z", charactersIgnoringModifiers: "z",
                                       isARepeat: false, keyCode: 6) else { return finish() }
        var undone = 0
        controller.current?.onUndoneItem = { undone += 1 }
        window.makeFirstResponder(wv)
        if !wv.performKeyEquivalent(with: e) { wv.keyDown(with: e) }
        waitFor({ undone == 1 }, "Cmd-Z undoes a pick") { [self] in
            after(0.3) { [self] in
                let sels = manager.items.selectors(for: page)
                js("getComputedStyle(document.getElementById('x, body')).display") { [self] d in
                    check(sels.count == 3 && !sels.contains { $0.hasPrefix("div#x") } && (d as? String) == "block",
                          "Cmd-Z brings back the last item, at once and for the engine (\(d ?? "nil"), \(sels))")
                    undoButton { undone }
                }
            }
        }
    }

    private func undoButton(undone: @escaping () -> Int) {
        hideJS("return zsHide.buttonCenter(true)") { [self] r in
            let a = (r as? [Double]) ?? [0, 0]
            send([.mouseMoved, .leftMouseDown, .leftMouseUp], at: CGPoint(x: a.first ?? 0, y: a.last ?? 0), in: controller)
            waitFor({ undone() == 2 }, "the Undo button undoes a pick") { [self] in
                after(0.3) { [self] in
                    let sels = manager.items.selectors(for: page)
                    display("promo") { [self] p in
                        js("getComputedStyle(document.querySelector('aside.ad')).display") { [self] d in
                            check(sels.count == 2 && sels.first == "div#promo" && (d as? String) == "block" && p == "none",
                                  "the Undo button brings back the one before; the others stay hidden (\(d ?? "nil"), \(sels))")
                            hideJS("return zsHide.undoShown()") { [self] shown in
                                check((shown as? Bool) == true, "Undo stays while there is more to undo")
                                controller.current?.onUndoneItem = nil
                                repick()
                            }
                        }
                    }
                }
            }
        }
    }

    /// Picked again after the undos, for the checks that follow.
    private func repick() {
        click(selector: "aside.ad") { [self] in
            waitFor({ [self] in manager.count(for: page) == 3 }, "the aside is picked again") { [self] in
                after(0.3) { [self] in
                    click(selector: "[id=\"x, body\"]") { [self] in
                        waitFor({ [self] in manager.count(for: page) == 4 }, "the hostile box is picked again") { [self] in loose() }
                    }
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
                                    privateUndoAndDone(pw, picks: { got })
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    /// Undo in a private window brings the item back (nothing was saved);
    /// the Done button ends picking and hides nothing under the banner.
    private func privateUndoAndDone(_ pw: BrowserWindowController, picks: @escaping () -> Int) {
        var undone = 0
        pw.current?.onUndoneItem = { undone += 1 }
        let center: (Bool, @escaping (CGPoint) -> Void) -> Void = { undo, then in
            pw.current?.hideCall("return zsHide.buttonCenter(u)", ["u": undo]) { r in
                let a = (r as? [Double]) ?? [0, 0]
                then(CGPoint(x: a.first ?? 0, y: a.last ?? 0))
            }
        }
        center(true) { [self] p in
            send([.mouseMoved, .leftMouseDown, .leftMouseUp], at: p, in: pw)
            waitFor({ undone == 1 }, "private Undo") { [self] in
                after(0.3) { [self] in
                    display("promo", in: pw) { [self] d in
                        check(d == "block" && manager.count(for: page) == 0, "Undo in a private window brings it back (\(d))")
                        center(false) { [self] p in
                            send([.mouseMoved, .leftMouseDown, .leftMouseUp], at: p, in: pw)
                            waitFor({ pw.current?.isHidingItems == false }, "the Done button ends picking") { [self] in
                                check(picks() == 1, "a click on the banner picks nothing under it (\(picks()))")
                                pw.window?.close()
                                clearHistory()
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

    /// Runs in the picker's own world (the page can't).
    private func hideJS(_ body: String, _ then: @escaping (Any?) -> Void) {
        guard let tab = controller.current else { return then(nil) }
        tab.hideCall(body) { then($0) }
    }

    private func rightClick(atElement id: String, then: @escaping (NSMenu?) -> Void) {
        center(id) { [self] p in rightClick(at: p, then: then) }
    }

    /// A real right-click at a point of the page; the menu WebKit built
    /// (ours added) is handed over, then closed.
    private func rightClick(at p: CGPoint, then: @escaping (NSMenu?) -> Void) {
        guard let wv = controller.current?.liveWebView, let window = controller.window else { return then(nil) }
        var done = false
        controller.contextMenuForTest = { [weak self] menu in
            guard !done else { return }
            done = true
            var ticks = 0
            let t = Timer(timeInterval: 0.2, repeats: true) { timer in
                menu.cancelTracking()
                ticks += 1
                if ticks >= 5 { timer.invalidate() }
            }
            RunLoop.main.add(t, forMode: .eventTracking)
            RunLoop.main.add(t, forMode: .default)
            self?.after(1.5) { self?.controller.contextMenuForTest = nil; then(menu) }
        }
        after(5) { [self] in if !done { done = true; controller.contextMenuForTest = nil; then(nil) } }
        let loc = wv.convert(NSPoint(x: p.x, y: wv.isFlipped ? p.y : wv.bounds.height - p.y), to: nil)
        for type in [NSEvent.EventType.rightMouseDown, .rightMouseUp] {
            if let e = NSEvent.mouseEvent(with: type, location: loc, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                          windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                          pressure: type == .rightMouseDown ? 1 : 0) {
                if type == .rightMouseDown { wv.rightMouseDown(with: e) } else { wv.rightMouseUp(with: e) }
            }
        }
    }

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
