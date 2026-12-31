import AppKit
import BrowserCore
import WebKit

/// `ZeroBrowser --closedwindow-test out.png http://127.0.0.1:PORT/other.html`
/// (serve Tests/PinPages). Closes and reopens windows and checks: a closed
/// normal window comes back with ⇧⌘T in its place with the same tabs in the
/// same order, pinned and asleep, the same tab in front, its back history and
/// its own closed tabs; ⇧⌘T brings back whichever closed last, window or tab,
/// and File ▸ Reopen says which; closing the last tab with ⌘W makes a window
/// that reopens with it; a window merged away or a private window is never
/// kept; a private window's ⇧⌘T never brings back a normal window; History ▸
/// Reopen Last Closed Window is greyed out with nothing to reopen; Search
/// Tabs lists a closed window as one row (not in a private window) and
/// Return reopens it; History ▸ Recently Closed lists closed tabs and windows
/// newest first and reopens the chosen one (a private window: only its own
/// tabs); Clear History forgets closed windows.
/// Prints PASS/FAIL per check, exits 0 only if all pass.
final class ClosedWindowTest {
    let controller: BrowserWindowController
    let output: URL
    let page: URL
    private var failures = 0

    init(controller: BrowserWindowController, output: URL, page: URL) {
        self.controller = controller
        self.output = output
        self.page = page
    }

    private var app: AppDelegate! { NSApp.delegate as? AppDelegate }
    private var stack: Int { app.closedWindows.entries.count }

    private func check(_ ok: Bool, _ name: String) {
        print("closedwindow-test: \(ok ? "PASS" : "FAIL") \(name)")
        if !ok { failures += 1 }
    }

    private func sleeping(_ title: String, _ url: String, in w: BrowserWindowController, pinned: Bool = false) {
        w.makeTab(selecting: false, restoring: Tab.Closed(index: w.tabs.count, url: URL(string: url), title: title, state: nil, pinned: pinned))
    }

    private func newWindow(_ mode: BrowsingMode = .normal) -> BrowserWindowController {
        let w = BrowserWindowController(initialURL: nil, mode: mode)
        app.show(w)
        return w
    }

    /// File ▸ Reopen Closed Tab/Window as `w` validates it.
    private func reopenItem(_ w: BrowserWindowController) -> (title: String, enabled: Bool) {
        let item = NSMenuItem(title: "Reopen Closed Tab", action: #selector(BrowserWindowController.reopenClosedTab(_:)), keyEquivalent: "T")
        let ok = w.validateMenuItem(item)
        return (item.title, ok)
    }

    private func historyItemEnabled() -> Bool {
        app.validateMenuItem(NSMenuItem(title: "Reopen Last Closed Window", action: #selector(AppDelegate.reopenClosedWindow(_:)), keyEquivalent: ""))
    }

    private var newest: BrowserWindowController? { app.windows.last }

    func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) { [weak self] in
            print("closedwindow-test: FAIL timed out"); self?.failures += 1; self?.finish()
        }
        check(!historyItemEnabled(), "History ▸ Reopen Last Closed Window is greyed out with nothing closed")
        check(reopenItem(controller).enabled == false, "⇧⌘T is greyed out with nothing to reopen")
        controller.open(page, typed: true)

        // B: a live tab with back history, a pinned and a plain sleeping tab, one closed tab.
        let b = newWindow()
        b.open(page, typed: true)
        after(1.5) { [self] in
            b.open(page.deletingLastPathComponent().appendingPathComponent("links.html"), typed: true)
            after(1.5) { [self] in buildB(b) }
        }
    }

    private func buildB(_ b: BrowserWindowController) {
        check(b.current?.liveWebView?.canGoBack == true, "setup: the first tab has a page to go back to")
        sleeping("Alpha docs", "https://docs.alpha.example/guide", in: b, pinned: true)
        sleeping("Bravo weather", "https://weather.example/bravo", in: b)
        sleeping("Charlie closed", "https://charlie.example/", in: b)
        if let charlie = b.tabs.last { b.close(charlie) }
        if let bravo = b.tabs.first(where: { $0.displayTitle == "Bravo weather" }) { b.select(bravo) }
        let titles = b.tabs.map(\.displayTitle)
        let frame = NSRect(x: 80, y: 60, width: 1100, height: 700)
        b.window?.setFrame(frame, display: false)
        let liveCount = app.windows.count
        b.window?.close()
        after(0.5) { [self] in
            check(app.windows.count == liveCount - 1 && stack == 1, "a closed normal window is kept to reopen (\(stack))")
            let item = reopenItem(controller)
            check(item == ("Reopen Closed Window", true), "File ▸ Reopen says Reopen Closed Window (\(item))")
            check(historyItemEnabled(), "History ▸ Reopen Last Closed Window is enabled")
            controller.reopenClosedTab(nil) // ⇧⌘T
            after(1.0) { [self] in reopened(titles: titles, frame: frame) }
        }
    }

    private func reopened(titles: [String], frame: NSRect) {
        guard let r = newest, r !== controller else { check(false, "⇧⌘T reopens the window"); return finish() }
        check(stack == 0, "the reopened window leaves the list")
        check(r.tabs.map(\.displayTitle) == titles, "same tabs in the same order (\(r.tabs.map(\.displayTitle)) vs \(titles))")
        check(r.current?.displayTitle == "Bravo weather", "the same tab is in front (\(r.current?.displayTitle ?? "none"))")
        check(r.tabs.first?.isPinned == true, "the pinned tab is still pinned")
        check(r.tabs.filter { $0 !== r.current }.allSatisfy(\.isSuspended), "the tabs behind come back asleep")
        check(r.window.map { NSEqualRects($0.frame, frame) } == true, "it comes back where it was (\(r.window?.frame ?? .zero))")
        check(r.closedTabEntries.map(\.title) == ["Charlie closed"], "its own closed tabs come back with it")
        check(r.window?.isVisible == true, "the window is on screen")
        if let first = r.tabs.first(where: { $0.url?.lastPathComponent == "links.html" }) { r.select(first) }
        after(1.5) { [self] in
            check(r.current?.liveWebView?.canGoBack == true, "the woken tab still has its back history")
            r.window?.contentView?.layoutSubtreeIfNeeded()
            let url = URL(fileURLWithPath: output.deletingPathExtension().path + "-reopened.png")
            SelfTest.writeWindowPNG(of: r, to: url) { [self] error in
                print("closedwindow-test: \(error.map { "screenshot failed \($0)" } ?? "wrote \(url.path)")")
                ordering(r)
            }
        }
    }

    /// A tab closed, then a window: ⇧⌘T brings back the window, then the tab.
    private func ordering(_ r: BrowserWindowController) {
        sleeping("Delta news", "https://news.example/delta", in: controller)
        if let delta = controller.tabs.last { controller.close(delta) }
        after(0.1) { [self] in
            r.window?.close()
            after(0.5) { [self] in
                check(reopenItem(controller) == ("Reopen Closed Window", true), "the window closed after the tab comes first")
                controller.reopenClosedTab(nil)
                after(0.5) { [self] in
                    check(newest?.tabs.count == 3 && stack == 0, "⇧⌘T brought the window back")
                    check(reopenItem(controller) == ("Reopen Closed Tab", true), "then File ▸ Reopen says Reopen Closed Tab")
                    controller.reopenClosedTab(nil)
                    check(controller.tabs.last?.displayTitle == "Delta news", "and ⇧⌘T brings the tab back in its window")
                    check(reopenItem(controller).enabled == false, "then nothing is left to reopen")
                    newest?.window?.close()
                    after(0.5) { [self] in lastTab() }
                }
            }
        }
    }

    /// ⌘W on a window's only tab closes it; ⇧⌘T brings it back with that tab.
    private func lastTab() {
        app.closedWindows = ClosedTabStack(limit: ClosedWindows.limit)
        let d = newWindow()
        d.open(page.deletingLastPathComponent().appendingPathComponent("links.html"), typed: true)
        after(1.5) { [self] in
            d.closeTab(nil) // ⌘W
            after(0.5) { [self] in
                check(stack == 1 && app.closedWindows.entries.last?.tabs.map(\.title) == ["Links from a pinned tab"],
                      "⌘W on the last tab keeps its window with that tab (\(app.closedWindows.entries.last?.tabs.map(\.title) ?? []))")
                check(app.closedWindows.entries.last?.closedTabs.isEmpty == true, "that tab isn't also a closed tab of it")
                controller.reopenClosedTab(nil)
                after(1.0) { [self] in
                    check(newest !== controller && newest?.tabs.map(\.displayTitle) == ["Links from a pinned tab"],
                          "it reopens with its tab (\(newest?.tabs.map(\.displayTitle) ?? []))")
                    newest?.window?.close()
                    app.closedWindows = ClosedTabStack(limit: ClosedWindows.limit)
                    merged()
                }
            }
        }
    }

    /// Windows merged into this one and private windows are never kept.
    private func merged() {
        let e = newWindow()
        sleeping("Foxtrot shop", "https://shop.example/foxtrot", in: e)
        after(0.5) { [self] in
            controller.mergeAllWindows(nil)
            after(0.5) { [self] in
                check(!app.windows.contains { $0 === e } && stack == 0, "a window merged away is not kept (\(stack))")
                let p = newWindow(.private)
                sleeping("Secret private thing", "https://secret.example/", in: p)
                after(0.5) { [self] in
                    p.window?.close()
                    after(0.5) { [self] in
                        check(stack == 0, "a closed private window is never kept")
                        let f = newWindow()
                        sleeping("Golf club", "https://golf.example/", in: f)
                        after(0.3) { [self] in
                            f.window?.close()
                            let p2 = newWindow(.private)
                            after(0.5) { [self] in
                                check(stack == 1, "setup: a normal window is waiting")
                                check(reopenItem(p2).enabled == false, "a private window's ⇧⌘T never brings back a normal window")
                                let before = app.windows.count
                                p2.reopenClosedTab(nil)
                                check(app.windows.count == before && stack == 1, "⇧⌘T in a private window opened nothing")
                                searching(p2)
                            }
                        }
                    }
                }
            }
        }
    }

    private func type(_ s: TabSearchOverlay, _ text: String) {
        s.field.stringValue = text
        s.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: s.field))
    }

    /// Search Tabs ▸ Recently Closed lists a closed window as one row (never
    /// in a private window), found by any of its tabs; Return reopens it whole.
    private func searching(_ p2: BrowserWindowController) {
        p2.searchTabs(nil)
        let privRows = p2.tabSearch?.rowsForTest ?? []
        check(p2.tabSearch?.isShown == true && !privRows.contains { $0.hasPrefix("closedwindow:") },
              "a private window's Search Tabs never lists a closed normal window (\(privRows))")
        p2.searchTabs(nil)
        p2.window?.close()
        controller.window?.makeKeyAndOrderFront(nil)
        controller.searchTabs(nil)
        guard let s = controller.tabSearch, s.isShown else { check(false, "⇧⌘A shows Search Tabs"); return finish() }
        let rows = s.rowsForTest
        check(rows.filter { $0.hasPrefix("closedwindow:") }.count == 1 && rows.contains { $0.hasPrefix("closedwindow:2:") },
              "the closed window is one Recently Closed row, with its 2 tabs (\(rows))")
        type(s, "golf")
        let found = s.rowsForTest
        check(found.contains("closedwindow:2:Golf club"), "a tab behind finds its window, shown by that tab (\(found))")
        guard let i = found.firstIndex(of: "closedwindow:2:Golf club") else { return finish() }
        let png = URL(fileURLWithPath: output.deletingPathExtension().path + "-search.png")
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        SelfTest.writeWindowPNG(of: controller, to: png) { [self] error in
            print("closedwindow-test: \(error.map { "screenshot failed \($0)" } ?? "wrote \(png.path)")")
            s.pick(i) // Return
            after(0.5) { [self] in
                check(newest !== controller && newest?.tabs.map(\.displayTitle).last == "Golf club" && stack == 0,
                      "Return reopens the whole window and it leaves the list (\(newest?.tabs.map(\.displayTitle) ?? []))")
                newest?.window?.close()
                after(0.3) { [self] in
                    check(stack == 1, "setup: it is waiting again")
                    // ⇧⌘T with Settings in front reaches the app delegate, which hands it to the front browser window.
                    let item = NSMenuItem(title: "Reopen Closed Tab", action: #selector(BrowserWindowController.reopenClosedTab(_:)), keyEquivalent: "T")
                    check(app.validateMenuItem(item) && item.title == "Reopen Closed Window",
                          "with no browser window in front, ⇧⌘T still offers the closed window (\(item.title))")
                    if let win = controller.window {
                        let alert = NSAlert()
                        alert.messageText = "Sheet"
                        alert.beginSheetModal(for: win)
                        let blocked = NSMenuItem(title: "Reopen Closed Tab", action: #selector(BrowserWindowController.reopenClosedTab(_:)), keyEquivalent: "T")
                        check(win.attachedSheet != nil && !app.validateMenuItem(blocked), "with a sheet on the front window, ⇧⌘T stays greyed out")
                        win.endSheet(alert.window)
                    }
                    app.reopenClosedTab(nil)
                    check(stack == 0 && newest !== controller, "and brings it back")
                    newest?.window?.close()
                    check(stack == 1, "setup: closed again")
                    recentMenu { [self] in clearing() }
                }
            }
        }
    }

    private var menu: HistoryMenu { HistoryMenu.shared }
    private func recentItems(_ front: BrowserWindowController?) -> [NSMenuItem] {
        menu.fillRecentlyClosed(front: front)
        return menu.recentlyClosedMenu.items
    }

    /// History ▸ Recently Closed: this window's closed tabs and closed
    /// windows, newest first; each item reopens its own; a private window
    /// lists only its own tabs and its tabs never show in a normal window.
    private func recentMenu(then next: @escaping () -> Void) {
        let built = HistoryMenu().build()
        let sub = built.items.first { $0.title == "Recently Closed" }?.submenu
        check(sub?.items.map(\.title) == ["No Recently Closed Items"], "History has a Recently Closed submenu, never empty (\(sub?.items.map(\.title) ?? []))")
        sleeping("Hotel menu", "https://hotel.example/", in: controller)
        if let hotel = controller.tabs.last { controller.close(hotel) }
        var items = recentItems(controller)
        let titles = items.map(\.title)
        print("closedwindow-test: Recently Closed: \(titles)")
        check(titles.count == 2 && titles.first == "Hotel menu" && titles.last?.hasSuffix(" and 1 More Tab") == true,
              "the tab closed last comes first, then the window as its front tab and 1 more (\(titles))")
        check(items.last?.image != nil && items.last?.toolTip?.contains("Golf club") == true,
              "the window item has a window symbol and lists its tabs (\(items.last?.toolTip ?? "none"))")
        check(items.allSatisfy { $0.isEnabled && $0.target === menu && menu.validateMenuItem($0) }, "the items can be chosen")
        if let win = controller.window, let tab = items.first {
            let alert = NSAlert()
            alert.messageText = "Sheet"
            alert.beginSheetModal(for: win)
            check(!menu.validateMenuItem(tab), "a tab item is greyed out while its window shows a sheet")
            win.endSheet(alert.window)
        }
        let before = controller.tabs.count
        if let tab = items.first { menu.reopenRecentTab(tab) }
        check(controller.tabs.count == before + 1 && controller.current?.displayTitle == "Hotel menu"
              && controller.closedTabEntries.isEmpty, "choosing the tab reopens it in its window, in front")
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        let png = URL(fileURLWithPath: output.deletingPathExtension().path + "-menu-reopened.png")
        SelfTest.writeWindowPNG(of: controller, to: png) { [self] error in
            print("closedwindow-test: \(error.map { "screenshot failed \($0)" } ?? "wrote \(png.path)")")
            recentWindow(then: next)
        }
    }

    private func recentWindow(then next: @escaping () -> Void) {
        var items = recentItems(controller)
        check(items.map(\.title).count == 1 && items.first?.image != nil, "the reopened tab left the menu (\(items.map(\.title)))")
        if let w = items.first { menu.reopenRecentWindow(w) }
        after(0.5) { [self] in
            check(stack == 0 && newest !== controller && newest?.tabs.map(\.displayTitle).last == "Golf club",
                  "choosing the window reopens it whole (\(newest?.tabs.map(\.displayTitle) ?? []))")
            items = recentItems(controller)
            check(items.count == 1 && items.first?.title == "No Recently Closed Items" && items.first?.isEnabled == false,
                  "with nothing closed, one greyed-out row (\(items.map(\.title)))")
            newest?.window?.close()
            after(0.3) { [self] in
                let p = newWindow(.private)
                sleeping("Secret menu tab", "https://secret.example/menu", in: p)
                if let s = p.tabs.last { p.close(s) }
                let priv = recentItems(p).map(\.title)
                check(stack == 1 && priv == ["Secret menu tab"], "a private window lists only its own closed tabs (\(priv))")
                menu.menuDidClose(menu.recentlyClosedMenu)
                let left = menu.recentlyClosedMenu.items.map(\.title)
                check(left == ["No Recently Closed Items"], "closed, the menu keeps none of them (\(left))")
                let normal = recentItems(controller).map(\.title)
                check(!normal.contains("Secret menu tab") && normal.count == 1, "a normal window never lists a private window's tab (\(normal))")
                check(app.frontBrowserWindow != nil, "the front browser window is found for the menu")
                p.window?.close()
                after(0.3) { [self] in reopenAll(then: next) }
            }
        }
    }

    /// Recently Closed ▸ Reopen All Tabs: last, with two or more closed tabs;
    /// every one back in its place, the one closed last in front, the others
    /// asleep; greyed out while the window shows a sheet.
    private func reopenAll(then next: @escaping () -> Void) {
        controller.window?.makeKeyAndOrderFront(nil)
        let start = controller.tabs.count
        for (t, u) in [("Alpha all", "https://alpha.example/"), ("Bravo all", "https://bravo.example/"), ("Charlie all", "https://charlie.example/")] {
            sleeping(t, u, in: controller)
        }
        // A pinned one too: it goes back into the pinned block.
        sleeping("Delta pinned", "https://delta.example/", in: controller, pinned: true)
        let order = controller.tabs.map(\.displayTitle)
        func named(_ n: String) -> Tab? { controller.tabs.first { $0.displayTitle == n } }
        func allItem(_ items: [NSMenuItem]) -> [NSMenuItem] { items.filter { $0.action == #selector(HistoryMenu.reopenAllRecentTabs(_:)) } }
        if let b = named("Bravo all") { controller.close(b) }
        if let d = named("Delta pinned") { controller.close(d) }
        if let a = named("Alpha all") { controller.close(a) }
        let items = recentItems(controller)
        let all = allItem(items)
        check(all.count == 1 && all.first?.title == "Reopen All 3 Tabs" && items.last === all.first
              && items.dropLast().last?.isSeparatorItem == true && all.first.map(menu.validateMenuItem) == true,
              "with 3 closed tabs (one pinned), Reopen All 3 Tabs comes last, after a separator (\(items.map(\.title)))")
        if let win = controller.window, let item = all.first {
            let alert = NSAlert()
            alert.messageText = "Sheet"
            alert.beginSheetModal(for: win)
            check(win.attachedSheet != nil && !menu.validateMenuItem(item), "Reopen All is greyed out while the window shows a sheet")
            win.endSheet(alert.window)
        }
        if let item = all.first { menu.reopenAllRecentTabs(item) }
        let now = controller.tabs.map(\.displayTitle)
        check(now == order && controller.current?.displayTitle == "Alpha all" && controller.closedTabEntries.isEmpty,
              "every closed tab is back in its place, the one closed last in front (\(now))")
        check(named("Bravo all")?.liveWebView == nil, "the others come back asleep")
        check(allItem(recentItems(controller)).isEmpty, "with nothing closed, no Reopen All item")
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        let png = URL(fileURLWithPath: output.deletingPathExtension().path + "-reopen-all.png")
        SelfTest.writeWindowPNG(of: controller, to: png) { [self] error in
            print("closedwindow-test: \(error.map { "screenshot failed \($0)" } ?? "wrote \(png.path)")")
            if let c = named("Charlie all") { controller.close(c) }
            check(allItem(recentItems(controller)).isEmpty, "with one closed tab, no Reopen All item (that tab's own item does it)")
            controller.reopenAllClosedTabs()
            for n in ["Alpha all", "Bravo all", "Charlie all", "Delta pinned"] { if let t = named(n) { controller.close(t, remember: false) } }
            check(controller.tabs.count == start, "tidy: the window has its tabs from before (\(controller.tabs.count) vs \(start))")
            after(0.3) { next() }
        }
    }

    /// Clear History forgets closed windows, and Search Tabs drops them.
    private func clearing() {
        controller.window?.makeKeyAndOrderFront(nil)
        if controller.tabSearch?.isShown != true { controller.searchTabs(nil) }
        let listed = controller.tabSearch?.rowsForTest ?? []
        check(listed.contains { $0.hasPrefix("closedwindow:") }, "setup: Search Tabs lists it (\(listed))")
        // "since now" removes no real history entry, but closed windows all go.
        HistoryMenu.clear(since: Date(), websiteData: false)
        check(stack == 0 && !historyItemEnabled(), "Clear History forgets closed windows (their tabs' history)")
        after(0.3) { [self] in
            let left = controller.tabSearch?.rowsForTest ?? []
            check(!left.contains { $0.hasPrefix("closedwindow:") }, "and a Search Tabs list that is up drops their rows (\(left))")
            finish()
        }
    }

    private func finish() {
        print("closedwindow-test: \(failures == 0 ? "ALL PASS" : "\(failures) FAILED")")
        let code: Int32 = failures == 0 ? 0 : 1
        DispatchQueue.main.async { exit(code) }
    }

    private func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }
}
