import AppKit
import BrowserCore
import WebKit

/// `ZeroBrowser --linkclick-test out.png http://127.0.0.1:8812/index.html`
/// (serve Tests/LinkClickPages on 8812).
///
/// Real mouse events on page links: ⌘-click opens a background tab right
/// after this one, a second ⌘-click goes after the first (click order),
/// ⌘⇧-click opens a tab and switches to it, a target=_blank link ⌘-clicked
/// stays behind, a middle click opens a background tab; a page script's
/// synthetic ⌘-click and a plain click load in the tab as usual. The new
/// tabs are the page's own noopener opens (no opener, the page as
/// Referer). PASS/FAIL per check, exit 0 only if all pass.
final class LinkClickTest {
    let controller: BrowserWindowController
    let output: URL
    let page: URL
    private var failures = 0
    private var origin: String { "http://\(page.host!):\(page.port!)" }

    init(controller: BrowserWindowController, output: URL, page: URL) {
        self.controller = controller
        self.output = output
        self.page = page
    }

    private func check(_ ok: Bool, _ name: String) {
        print("linkclick-test: \(ok ? "PASS" : "FAIL") \(name)")
        if !ok { failures += 1 }
    }

    func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        after(150) { [weak self] in print("linkclick-test: FAIL timed out"); self?.failures += 1; self?.finish() }
        waitReady { [self] in
            openIndex { [self] in commandClick() }
        }
    }

    private var index: Tab? { controller.tabs.first { $0.committedURL?.path == "/index.html" } }
    private func tab(_ n: Int) -> Tab? { controller.tabs.first { $0.committedURL?.query == "n=\(n)" } }
    private func position(_ t: Tab?) -> Int? { t.flatMap { t in controller.tabs.firstIndex { $0 === t } } }

    // 1. ⌘-click: a background tab right after this one; 2. another, after it.
    private func commandClick() {
        let before = controller.tabs.count
        click("a1", flags: .command)
        waitFor({ [self] in tab(1) }) { [self] t in
            check(controller.tabs.count == before + 1, "⌘-click: one new tab")
            check(controller.current === index, "⌘-click: this tab stays in front")
            check(position(t) == position(index).map { $0 + 1 }, "⌘-click: the new tab is right after this one")
            check(index?.committedURL?.path == "/index.html", "⌘-click: this tab didn't navigate")
            pageInfo(t) { [self] opener, ref in
                check(opener == "no opener", "⌘-click: the new page has no opener: \(opener)")
                check(ref == origin + "/index.html", "⌘-click: the link's page is the Referer, as for a click: \(ref)")
                // Quick second ⌘-click (well under the pop-up gate's 1 s).
                click("a2", flags: .command)
                waitFor({ [self] in tab(2) }) { [self] t2 in
                    check(controller.tabs.count == before + 2, "second ⌘-click 0.4 s later: another tab")
                    check(position(t2) == position(t).map { $0 + 1 }, "second ⌘-click: after the first (click order)")
                    check(controller.current === index, "second ⌘-click: still in front")
                    commandShiftClick()
                }
            }
        }
    }

    // 3. ⌘⇧-click: a tab you switch to.
    private func commandShiftClick() {
        click("a3", flags: [.command, .shift])
        waitFor({ [self] in tab(3) }) { [self] t in
            check(t != nil && controller.current === t, "⌘⇧-click: the new tab is in front")
            if let index { controller.select(index) }
            after(0.5) { [self] in blankLink() }
        }
    }

    // 4. target=_blank, ⌘-clicked: stays behind.
    private func blankLink() {
        click("blank", flags: .command)
        waitFor({ [self] in tab(4) }) { [self] t in
            check(t != nil, "⌘-click on target=_blank: a new tab")
            check(controller.current === index, "⌘-click on target=_blank: this tab stays in front")
            middleClick()
        }
    }

    // 5. Middle click.
    private func middleClick() {
        let before = controller.tabs.count
        click("mid", flags: [], middle: true)
        waitFor({ [self] in tab(5) }) { [self] t in
            check(t != nil && controller.tabs.count == before + 1,
                  "middle click: a new tab (tabs \(controller.tabs.count - before) more, front: \(controller.current?.committedURL?.absoluteString ?? "nil"))")
            check(controller.current === index, "middle click: this tab stays in front")
            SelfTest.writeWindowPNG(of: controller, to: output) { [self] _ in
                print("linkclick-test: wrote \(output.path)")
                syntheticClick()
            }
        }
    }

    // 6. A page script's ⌘-click: not the user's, so the page's own navigation.
    private func syntheticClick() {
        let before = controller.tabs.count
        controller.current?.liveWebView?.evaluateJavaScript(
            "document.getElementById('fake').dispatchEvent(new MouseEvent('click', {bubbles: true, cancelable: true, metaKey: true}))") { _, _ in }
        after(2) { [self] in
            check(controller.tabs.count == before, "a script's ⌘-click: no new tab (\(controller.tabs.count - before) opened)")
            if let t = tab(6) { check(t === controller.current || !controller.tabs.contains { $0 === t }, "a script's ⌘-click: not a background tab") }
            noReferrer()
        }
    }

    // 6b. rel=noreferrer: the new tab gets no Referer either.
    private func noReferrer() {
        openIndex { [self] in
            click("noref", flags: .command)
            waitFor({ [self] in tab(8) }) { [self] t in
                check(t != nil, "⌘-click on rel=noreferrer: a new tab")
                pageInfo(t) { [self] _, ref in
                    check(ref == "", "⌘-click on rel=noreferrer: no Referer: \(ref)")
                    bomb("bomb", "b") { [self] in bomb("bomb2", "c") { [self] in plainClick() } }
                }
            }
        }
    }

    // 6c. One real click whose handler fires five synthetic ⌘-clicks: at
    // most one tab (they share the click's gesture), not five.
    private func bomb(_ button: String, _ prefix: String, then: @escaping () -> Void) {
        openIndex { [self] in
            let before = controller.tabs.count
            click(button, flags: [])
            after(2.5) { [self] in
                let opened = controller.tabs.filter { $0.committedURL?.query?.hasPrefix("n=\(prefix)") == true || ($0.liveWebView?.url?.query?.hasPrefix("n=\(prefix)") == true) }
                check(controller.tabs.count - before <= 1, "real click + 5 synthetic ⌘-clicks (\(button)): at most one new tab (\(controller.tabs.count - before) opened, \(opened.count) at n=\(prefix)…)")
                then()
            }
        }
    }

    // 7. A plain click: this tab.
    private func plainClick() {
        openIndex { [self] in
            let before = controller.tabs.count
            click("plain", flags: [])
            waitFor({ [self] in controller.current?.committedURL?.query == "n=7" ? controller.current : nil }) { [self] t in
                check(t != nil && controller.tabs.count == before, "plain click: loads in this tab")
                menuNewTab()
            }
        }
    }

    // 8. The link's context menu, from a real right-click: WebKit's lone
    // "Open Link in New Window" becomes New Tab, New Window and (⌥) New
    // Private Window, in its place.
    private var app: AppDelegate? { NSApp.delegate as? AppDelegate }
    private func item(_ menu: NSMenu?, _ kind: LinkMenu.Item) -> Int? {
        menu?.items.firstIndex { $0.identifier == BrowserWindowController.openLinkIdentifier(kind) }
    }

    private func menuNewTab() {
        openIndex { [self] in
            let before = controller.tabs.count
            rightClick("ctx", in: controller) { [self] menu in
                print("linkclick-test: menu: \(menu?.items.map { $0.isSeparatorItem ? "—" : $0.title } ?? [])")
                guard let menu, let t = item(menu, .newTab) else { check(false, "menu: Open Link in New Tab is there"); return finish() }
                check(item(menu, .newWindow) == t + 1 && item(menu, .newPrivateWindow) == t + 2, "menu: New Tab, New Window, New Private Window in a row")
                check(menu.items[t].title == "Open Link in New Tab" && menu.items[t + 1].title == "Open Link in New Window",
                      "menu: titles as in Safari")
                check(menu.items[t + 2].isAlternate && menu.items[t + 2].keyEquivalentModifierMask == .option,
                      "menu: New Private Window is New Window's ⌥ alternate")
                check(!menu.items.contains { $0.identifier == BrowserWindowController.webKitOpenLinkInNewWindowIdentifier },
                      "menu: WebKit's own New Window item is gone")
                // Safari's order: WebKit's Open Link (this tab), then ours where its New Window was.
                check(t == 0 || (t == 1 && menu.items[0].title == "Open Link"), "menu: right after Open Link, where WebKit's was (at \(t))")
                let shown = controller.current
                menu.performActionForItem(at: t)
                waitFor({ [self] in tab(9) }) { [self] nt in
                    check(nt != nil && controller.tabs.count == before + 1, "New Tab: one new tab")
                    check(controller.current === shown && shown != nil,
                          "New Tab: opens behind this tab (front: \(controller.current?.committedURL?.absoluteString ?? "nil"))")
                    check(position(nt) == position(shown).map { $0 + 1 },
                          "New Tab: right after this tab (\(position(nt) ?? -1) vs \(position(shown) ?? -1))")
                    pageInfo(nt) { [self] opener, ref in
                        check(opener == "no opener", "New Tab: no opener: \(opener)")
                        check(ref == "", "New Tab: no Referer (the menu can't see rel=noreferrer): \(ref)")
                        SelfTest.writeWindowPNG(of: controller, to: shot("menu-tab")) { [self] _ in
                            print("linkclick-test: wrote \(shot("menu-tab").path)")
                            menuNewWindow()
                        }
                    }
                }
            }
        }
    }

    private func shot(_ name: String) -> URL {
        URL(fileURLWithPath: output.deletingPathExtension().path + "-\(name).png")
    }

    private func otherWindow(_ probe: @escaping (BrowserWindowController) -> Bool) -> BrowserWindowController? {
        app?.windows.first { $0 !== controller && probe($0) }
    }

    private func waitWindow(_ probe: @escaping (BrowserWindowController) -> Bool, tries: Int = 60,
                            then: @escaping (BrowserWindowController?) -> Void) {
        if let w = otherWindow(probe), w.current?.liveWebView?.isLoading == false { return after(0.5) { then(w) } }
        guard tries > 0 else { return then(otherWindow(probe)) }
        after(0.1) { [self] in waitWindow(probe, tries: tries - 1, then: then) }
    }

    private func menuNewWindow() {
        let before = controller.tabs.count
        rightClick("ctxw", in: controller) { [self] menu in
            guard let i = item(menu, .newWindow) else { check(false, "New Window: the item is there"); return finish() }
            menu?.performActionForItem(at: i)
            waitWindow({ $0.current?.committedURL?.query == "n=10" }) { [self] w in
                check(w != nil, "New Window: a new window shows the link")
                check(w?.isPrivate == false, "New Window: a normal window, like this one")
                check(w?.tabs.count == 1, "New Window: with just that tab")
                check(controller.tabs.count == before, "New Window: no tab left behind here")
                check(!controller.tabs.contains { $0.committedURL?.query == "n=10" }, "New Window: the tab isn't in this window")
                pageInfo(w?.current) { [self] opener, ref in
                    check(opener == "no opener" && ref == "", "New Window: no opener, no Referer (\(opener), \(ref))")
                    w?.window?.close()
                    after(0.5) { [self] in menuPrivateWindow() }
                }
            }
        }
    }

    private func menuPrivateWindow() {
        let before = controller.tabs.count
        rightClick("ctxp", in: controller) { [self] menu in
            guard let i = item(menu, .newPrivateWindow) else { check(false, "New Private Window: the item is there"); return finish() }
            menu?.performActionForItem(at: i)
            waitWindow({ $0.current?.committedURL?.query?.hasPrefix("n=11") == true }) { [self] w in
                check(w?.isPrivate == true, "New Private Window: a private window shows the link")
                check(w?.current?.committedURL?.query == "n=11", "New Private Window: tracking taken out as typed: \(w?.current?.committedURL?.absoluteString ?? "nil")")
                check(controller.tabs.count == before, "New Private Window: nothing opened here")
                guard let w else { return finish() }
                SelfTest.writeWindowPNG(of: w, to: shot("menu-private")) { [self] _ in
                    print("linkclick-test: wrote \(shot("menu-private").path)")
                    privateMenu(w)
                }
            }
        }
    }

    // 9. In a private window: New Tab and New Window only (a new window is
    // private anyway), and New Window opens another private window.
    private func privateMenu(_ w: BrowserWindowController) {
        var done = false
        w.onFinishLoad = { [self, weak w] tab in
            guard !done, tab.committedURL?.path == "/index.html", let w else { return }
            done = true
            w.onFinishLoad = nil
            after(0.5) { [self] in
                rightClick("ctxw", in: w) { [self] menu in
                    check(item(menu, .newTab) != nil && item(menu, .newWindow) != nil, "private window: New Tab and New Window")
                    check(item(menu, .newPrivateWindow) == nil, "private window: no separate private item")
                    let windows = app?.windows.count ?? 0
                    if let i = item(menu, .newWindow) { menu?.performActionForItem(at: i) }
                    waitWindow({ $0 !== w && $0.current?.committedURL?.query == "n=10" }) { [self] w2 in
                        check(w2?.isPrivate == true, "private window: New Window is another private window")
                        check(w2.map { $0.dataStore !== w.dataStore } == true, "private window: with its own store")
                        check(app?.windows.count == windows + 1, "private window: one window more")
                        w2?.window?.close()
                        w.window?.close()
                        after(0.5) { [self] in javascriptLink() }
                    }
                }
            }
        }
        w.open(URL(string: origin + "/index.html")!, typed: true)
    }

    // 10. A javascript: link: WebKit's menu as it was, none of ours.
    private func javascriptLink() {
        rightClick("ctxjs", in: controller) { [self] menu in
            check(menu != nil, "javascript: link: a menu opened")
            check(item(menu, .newTab) == nil && item(menu, .newWindow) == nil, "javascript: link: none of our open items")
            after(0.5) { [self] in frameLink() }
        }
    }

    // 11. A link inside a cross-site frame: WebKit's menu (the top page must
    // not ask for the frame's link: its cookies, its pop-up rights).
    private func frameLink() {
        rightClick("frame", in: controller) { [self] menu in
            print("linkclick-test: frame menu: \(menu?.items.map { $0.isSeparatorItem ? "—" : $0.title } ?? [])")
            check(menu?.items.contains { $0.identifier == BrowserWindowController.copyLinkIdentifier } == true, "frame link: a link menu opened")
            check(item(menu, .newTab) == nil && item(menu, .newWindow) == nil, "frame link: none of our open items")
            after(0.5) { [self] in imageNewTab() }
        }
    }

    // 12. An image's menu: WebKit's "Open Image in New Window" becomes Open
    // Image in New Tab and New Window, in its place; a data: image and an
    // image inside a cross-site frame keep WebKit's menu.
    private func imageItem(_ menu: NSMenu?, _ kind: LinkMenu.Item) -> Int? {
        menu?.items.firstIndex { $0.identifier == BrowserWindowController.openImageIdentifier(kind) }
    }
    private func hasWebKitImageItem(_ menu: NSMenu?) -> Bool {
        menu?.items.contains { $0.identifier == BrowserWindowController.webKitOpenImageInNewWindowIdentifier } == true
    }

    private func imageInfo(_ tab: Tab?, then: @escaping (String, String) -> Void) {
        guard let wv = tab?.liveWebView else { return then("?", "?") }
        wv.evaluateJavaScript("[String(window.opener), document.referrer, document.contentType]") { v, _ in
            let a = v as? [String] ?? []
            print("linkclick-test: image page: \(a)")
            then(a.first ?? "?", a.count > 1 ? a[1] : "?")
        }
    }

    private func imageNewTab() {
        let before = controller.tabs.count
        rightClick("img", in: controller) { [self] menu in
            print("linkclick-test: image menu: \(menu?.items.map { $0.isSeparatorItem ? "—" : "\($0.title) [\($0.identifier?.rawValue ?? "")]" } ?? [])")
            guard let menu, let t = imageItem(menu, .newTab) else { check(false, "image: Open Image in New Tab is there"); return finish() }
            check(imageItem(menu, .newWindow) == t + 1, "image: New Tab, then New Window")
            check(menu.items[t].title == "Open Image in New Tab" && menu.items[t + 1].title == "Open Image in New Window",
                  "image: titles as in Safari")
            check(!hasWebKitImageItem(menu), "image: WebKit's own New Window item is gone")
            check(imageItem(menu, .newPrivateWindow) == nil && item(menu, .newTab) == nil, "image: no private item, no link items")
            let shown = controller.current
            // Click order, as for links: after the tab the menu's New Tab opened before (n=9).
            let previous = shown?.lastLinkTab ?? shown
            menu.performActionForItem(at: t)
            waitFor({ [self] in tab(20) }) { [self] nt in
                check(nt != nil && controller.tabs.count == before + 1, "image New Tab: one new tab")
                check(nt?.committedURL?.path == "/pic.svg", "image New Tab: shows the image: \(nt?.committedURL?.absoluteString ?? "nil")")
                check(controller.current === shown && shown != nil, "image New Tab: opens behind this tab")
                check(position(nt) == position(previous).map { $0 + 1 },
                      "image New Tab: after this tab's last link tab, in click order (\(position(nt) ?? -1) vs \(position(previous) ?? -1))")
                imageInfo(nt) { [self] opener, ref in
                    check(opener == "null", "image New Tab: no opener: \(opener)")
                    check(ref == "", "image New Tab: no Referer: \(ref)")
                    SelfTest.writeWindowPNG(of: controller, to: shot("image-tab")) { [self] _ in
                        print("linkclick-test: wrote \(shot("image-tab").path)")
                        imageNewWindow()
                    }
                }
            }
        }
    }

    private func imageNewWindow() {
        let before = controller.tabs.count
        rightClick("imgw", in: controller) { [self] menu in
            guard let i = imageItem(menu, .newWindow) else { check(false, "image New Window: the item is there"); return finish() }
            menu?.performActionForItem(at: i)
            waitWindow({ $0.current?.committedURL?.query == "n=21" }) { [self] w in
                check(w != nil && w?.isPrivate == false && w?.tabs.count == 1, "image New Window: a normal window with just the image")
                check(controller.tabs.count == before, "image New Window: no tab left behind here")
                imageInfo(w?.current) { [self] opener, ref in
                    check(opener == "null" && ref == "", "image New Window: no opener, no Referer (\(opener), \(ref))")
                    w?.window?.close()
                    after(0.5) { [self] in dataImage() }
                }
            }
        }
    }

    private func dataImage() {
        rightClick("imgdata", in: controller) { [self] menu in
            print("linkclick-test: data image menu: \(menu?.items.map { $0.isSeparatorItem ? "—" : $0.title } ?? [])")
            check(menu != nil && imageItem(menu, .newTab) == nil && imageItem(menu, .newWindow) == nil,
                  "data: image: none of our open items")
            after(0.5) { [self] in frameImage() }
        }
    }

    private func frameImage() {
        rightClick("frameimg", in: controller) { [self] menu in
            print("linkclick-test: frame image menu: \(menu?.items.map { $0.isSeparatorItem ? "—" : $0.title } ?? [])")
            check(hasWebKitImageItem(menu), "frame image: WebKit's image menu opened")
            check(imageItem(menu, .newTab) == nil && imageItem(menu, .newWindow) == nil, "frame image: none of our open items")
            optionClick()
        }
    }

    // 13. ⌥-click: the linked file downloads (the site's consent is asked
    // first; answered Don't Allow here, so nothing is written), the page
    // stays. A script's ⌥-click: the page's own navigation.
    private func optionClick() {
        let shown = controller.current
        let before = controller.tabs.count
        // The test can't hold the key: the check that ⌥ is really down sees it held.
        BrowserWindowController.heldModifiers = { .option }
        fetchSeen(clear: true) { [self] _ in
            click("alt", flags: .option)
            waitUntil({ DownloadManager.shared.hasPendingQuestion }) { [self] in
                BrowserWindowController.heldModifiers = { NSEvent.modifierFlags }
                let sheet = controller.window?.attachedSheet
                check(DownloadManager.shared.hasPendingQuestion && sheet != nil, "⌥-click: a download, the site's consent asked first")
                check(controller.current === shown && shown?.committedURL?.path == "/index.html", "⌥-click: the page stays")
                check(controller.tabs.count == before, "⌥-click: no new tab")
                let shot = shot("option-click")
                SelfTest.writeWindowPNG(of: controller, to: shot) { [self] _ in
                    print("linkclick-test: wrote \(shot.path)")
                    // Don't Allow (the first, default button): nothing is saved, and
                    // the site's later downloads are refused without asking.
                    if let sheet { controller.window?.endSheet(sheet, returnCode: .alertFirstButtonReturn) }
                    after(1) { [self] in
                        check(!DownloadManager.shared.hasPendingQuestion, "⌥-click: Don't Allow ends it")
                        fetchSeen(clear: false) { [self] seen in
                            check(!seen.contains("fbclid=ALT"), "⌥-click: the click ID never reached the server")
                            scriptOptionClick()
                        }
                    }
                }
            }
        }
    }

    // A page's altKey click: from a script alone, and from inside a real
    // plain click (it has that click's gesture): ⌥ isn't down, so both
    // navigate as usual (no download to pick for the user).
    private func scriptOptionClick() {
        controller.current?.liveWebView?.evaluateJavaScript(
            "document.getElementById('altfake').dispatchEvent(new MouseEvent('click', {bubbles: true, cancelable: true, altKey: true}))") { _, _ in }
        waitFor({ [self] in controller.current?.committedURL?.query == "n=15" ? controller.current : nil }) { [self] t in
            check(t != nil, "a script's ⌥-click: loads in the tab, no download")
            openIndex { [self] in
                click("altbomb", flags: [])
                waitFor({ [self] in controller.current?.committedURL?.query == "n=16" ? controller.current : nil }) { [self] t in
                    check(t != nil, "an altKey click from inside a plain click: loads in the tab, no download")
                    openIndex { [self] in switchToNewTabs() }
                }
            }
        }
    }

    // 14. Settings ▸ "Switch to new tabs right away" on: ⌘-click and the
    // menu's New Tab open in front, ⌘⇧-click behind (Safari's swap).
    private func switchToNewTabs() {
        BrowserSettings.setSwitchToNewTabs(true, in: AppSettings.defaults)
        guard let home = controller.current else { check(false, "switch on: a tab"); return finish() }
        click("sw1", flags: .command)
        waitFor({ [self] in tab(30) }) { [self] t in
            check(t != nil && controller.current === t, "switch on: ⌘-click opens the tab in front")
            controller.select(home)
            after(0.5) { [self] in
                click("sw2", flags: [.command, .shift])
                waitFor({ [self] in tab(31) }) { [self] t2 in
                    check(t2 != nil && controller.current === home, "switch on: ⌘⇧-click opens it behind")
                    rightClick("swm", in: controller) { [self] menu in
                        guard let i = item(menu, .newTab) else { check(false, "switch on: menu New Tab is there"); return finish() }
                        menu?.performActionForItem(at: i)
                        waitFor({ [self] in tab(32) }) { [self] t3 in
                            check(t3 != nil && controller.current === t3, "switch on: menu New Tab opens in front")
                            SelfTest.writeWindowPNG(of: controller, to: shot("switch")) { [self] _ in
                                print("linkclick-test: wrote \(shot("switch").path)")
                                BrowserSettings.setSwitchToNewTabs(false, in: AppSettings.defaults)
                                finish()
                            }
                        }
                    }
                }
            }
        }
    }

    private func waitUntil(_ probe: @escaping () -> Bool, tries: Int = 50, then: @escaping () -> Void) {
        if probe() || tries <= 0 { return after(0.3, then) }
        after(0.1) { [self] in waitUntil(probe, tries: tries - 1, then: then) }
    }

    private func fetchSeen(clear: Bool, then: @escaping (String) -> Void) {
        let u = URL(string: origin + (clear ? "/seen?clear" : "/seen"))!
        URLSession.shared.dataTask(with: u) { data, _, _ in
            let text = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            DispatchQueue.main.async { then(text) }
        }.resume()
    }

    /// A real right-click on the element; the menu WebKit built (ours
    /// added) is handed over, then closed.
    private func rightClick(_ id: String, in wc: BrowserWindowController, then: @escaping (NSMenu?) -> Void) {
        guard let wv = wc.current?.liveWebView, let window = wc.window else { return then(nil) }
        var done = false
        wc.contextMenuForTest = { [weak self] menu in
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
            self?.after(1.5) { wc.contextMenuForTest = nil; then(menu) }
        }
        after(5) { if !done { done = true; wc.contextMenuForTest = nil; then(nil) } }
        wv.evaluateJavaScript("(()=>{const e=document.getElementById('\(id)');e.scrollIntoView({block:'center'});const r=e.getBoundingClientRect();return [r.x+Math.min(20,r.width/2),r.y+r.height/2]})()") { v, _ in
            guard let xy = v as? [Double], xy.count == 2 else { print("linkclick-test: no element \(id)"); return }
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

    // MARK: helpers

    private func waitReady(_ then: @escaping () -> Void) {
        if ContentBlocker.shared.isReady { return then() }
        after(0.2) { [self] in waitReady(then) }
    }

    private func openIndex(_ then: @escaping () -> Void) {
        var done = false
        controller.onFinishLoad = { [weak self] tab in
            guard !done, tab.committedURL?.path == "/index.html" else { return }
            done = true
            self?.controller.onFinishLoad = nil
            self?.after(0.5) { then() }
        }
        controller.open(URL(string: origin + "/index.html")!, typed: true)
    }

    /// A real click on the element, straight to the web view (WebKit sees a
    /// user gesture with these modifier flags).
    private func click(_ id: String, flags: NSEvent.ModifierFlags, middle: Bool = false) {
        guard let wv = controller.current?.liveWebView, let window = controller.window else { return }
        let js = "(() => { const r = document.getElementById('\(id)').getBoundingClientRect(); return [r.x + Math.min(20, r.width / 2), r.y + r.height / 2]; })()"
        wv.evaluateJavaScript(js) { r, _ in
            guard let p = r as? [Double], p.count == 2 else { print("linkclick-test: no element \(id)"); return }
            let loc = wv.convert(NSPoint(x: p[0], y: wv.isFlipped ? p[1] : wv.bounds.height - p[1]), to: nil)
            if middle {
                // NSEvent.mouseEvent can't set the button: a CGEvent with the
                // center button. NSEvent(cgEvent:) has no window, so its
                // location is taken as window coordinates: put it there.
                let screen = loc
                let h = NSScreen.screens.first?.frame.height ?? 0
                for type in [CGEventType.otherMouseDown, .otherMouseUp] {
                    guard let cg = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: CGPoint(x: screen.x, y: h - screen.y),
                                           mouseButton: .center) else { continue }
                    cg.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(window.windowNumber))
                    cg.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(window.windowNumber))
                    guard let e = NSEvent(cgEvent: cg) else { continue }
                    if type == .otherMouseDown { wv.otherMouseDown(with: e) } else { wv.otherMouseUp(with: e) }
                }
                return
            }
            let types: [NSEvent.EventType] = [.leftMouseDown, .leftMouseUp]
            for type in types {
                let down = type == .leftMouseDown || type == .otherMouseDown
                if let e = NSEvent.mouseEvent(with: type, location: loc, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                              pressure: down ? 1 : 0) {
                    switch type {
                    case .leftMouseDown: wv.mouseDown(with: e)
                    case .leftMouseUp: wv.mouseUp(with: e)
                    case .otherMouseDown: wv.otherMouseDown(with: e)
                    default: wv.otherMouseUp(with: e)
                    }
                }
            }
        }
    }

    private func pageInfo(_ tab: Tab?, then: @escaping (String, String) -> Void) {
        guard let wv = tab?.liveWebView else { return then("?", "?") }
        wv.evaluateJavaScript("[document.getElementById('opener').textContent, document.referrer]") { v, _ in
            let a = v as? [String] ?? []
            then(a.first ?? "?", a.count > 1 ? a[1] : "?")
        }
    }

    private func waitFor(_ probe: @escaping () -> Tab?, tries: Int = 50, then: @escaping (Tab?) -> Void) {
        if let t = probe(), t.liveWebView?.isLoading == false { return after(0.4) { then(t) } }
        guard tries > 0 else { return then(probe()) }
        after(0.1) { [self] in waitFor(probe, tries: tries - 1, then: then) }
    }

    private func finish() {
        print("linkclick-test: \(failures == 0 ? "ALL PASS" : "\(failures) FAILED")")
        let code: Int32 = failures == 0 ? 0 : 1
        DispatchQueue.main.async { exit(code) }
    }

    private func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }
}
