import AppKit
import BrowserCore

/// `ZeroBrowser --history-file tmp.json --historywindow-test out.png` (serve Tests/PinPages on 8820): seeds a
/// throwaway history and checks Show All History (⌘Y): pages newest first
/// under Today / Yesterday / a date; the search field filters as the address
/// bar does, with "No Results"; a new visit shows up live; ⌫ deletes the
/// selected page from history; Return opens it in a new tab of the front
/// window; ⌘-Return opens pages behind the current tab in list order and
/// leaves the History window up, ⇧⌘ (or the Switch setting) in front; Open
/// in New Window makes one window with just those pages; closing the window
/// drops its list. Screenshots the window.
/// Prints PASS/FAIL per check, exits 0 only if all pass.
final class HistoryWindowTest {
    let controller: BrowserWindowController
    let output: URL
    private var failures = 0

    init(controller: BrowserWindowController, output: URL) {
        self.controller = controller
        self.output = output
    }

    private func check(_ ok: Bool, _ name: String) {
        print("historywindow-test: \(ok ? "PASS" : "FAIL") \(name)")
        if !ok { failures += 1 }
    }

    private var hw: HistoryWindowController { HistoryWindowController.shared }
    private var mgr: HistoryManager { HistoryManager.shared }

    func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in
            print("historywindow-test: FAIL timed out"); self?.failures += 1; self?.finish()
        }
        mgr.whenLoaded { [weak self] in self?.seeded() }
    }

    private func seed(_ url: String, _ title: String, daysAgo: Double) {
        guard let u = URL(string: url) else { return }
        if daysAgo == 0 { mgr.recordVisit(u, title: title, typed: false) } else {
            mgr.recordForTest(u, at: Date().addingTimeInterval(-daysAgo * 86_400))
            mgr.updateTitle(u, title: title)
        }
    }

    private func type(_ text: String) {
        hw.field.stringValue = text
        hw.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: hw.field))
    }

    private func select(_ title: String) {
        if let i = hw.rowsForTest.firstIndex(of: "page:\(title)") { hw.table.selectRowIndexes([i], byExtendingSelection: false) }
    }

    private func key(_ code: UInt16, _ chars: String, _ flags: NSEvent.ModifierFlags = []) -> NSEvent? {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: hw.window?.windowNumber ?? 0,
                         context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)
    }

    private func seeded() {
        mgr.clear(since: nil)
        // An hour-old visit could fall on yesterday right after midnight: all "today" visits are now.
        seed("https://shop.example/cart", "Cart", daysAgo: 1)
        seed("https://www.weather.example/", "Weather", daysAgo: 3)
        seed("http://127.0.0.1:8820/links.html", "Links page", daysAgo: 0)
        seed("http://127.0.0.1:8820/other.html", "Local page", daysAgo: 0)
        seed("https://news.example/today", "Morning news", daysAgo: 0)
        seed("https://docs.example/swift", "Swift docs", daysAgo: 0)

        let item = HistoryMenu().build().items.first { $0.title == "Show All History" }
        check(item?.keyEquivalent == "y" && item?.keyEquivalentModifierMask == .command, "History ▸ Show All History is ⌘Y")
        HistoryMenu.shared.showAllHistory(nil)
        check(hw.window?.isVisible == true && hw.window?.firstResponder === hw.field.currentEditor(), "⌘Y shows the History window, typing goes to its search field")
        let rows = hw.rowsForTest
        let third = HistoryList.title(of: Calendar.current.startOfDay(for: Date().addingTimeInterval(-3 * 86_400)), now: Date())
        let expected = ["header:Today", "page:Swift docs", "page:Morning news", "page:Local page", "page:Links page",
                        "header:Yesterday", "page:Cart", "header:\(third)", "page:Weather"]
        check(rows == expected, "newest first, under Today, Yesterday and the date (\(rows))")
        check(hw.footerForTest == "6 pages" && hw.emptyTextForTest == nil, "the footer counts the pages (\(hw.footerForTest))")

        hw.window?.contentView?.layoutSubtreeIfNeeded()
        shot("list") { [self] in announcing() }
    }

    /// VoiceOver is told once typing pauses, and the field's ⓧ clears the search.
    private func announcing() {
        type("swif")
        type("swift")
        check(hw.spoken == nil, "nothing is read out while typing goes on")
        after(HistoryWindowController.announceDelay + 0.3) { [self] in
            check(hw.spoken == "1 page", "once typing pauses VoiceOver hears the count (\(hw.spoken ?? "nothing"))")
            hw.field.stringValue = ""
            hw.searchChanged(hw.field) // the ⓧ button: an action, no text change
            check(hw.rowsForTest.count == 9 && hw.lastAnnouncement == nil && hw.spoken == nil,
                  "the field's ⓧ lists everything again (\(hw.rowsForTest.count))")
            searching()
        }
    }

    private func searching() {
        type("cart")
        check(hw.rowsForTest == ["header:Yesterday", "page:Cart"], "search filters by title or address (\(hw.rowsForTest))")
        check(hw.lastAnnouncement == "1 page", "VoiceOver hears what the search found (\(hw.lastAnnouncement ?? "nothing"))")
        type("https://www.weather")
        check(hw.rowsForTest.count == 2 && hw.rowsForTest.last == "page:Weather", "scheme and www. are ignored, as in the address bar (\(hw.rowsForTest))")
        type("nothing-like-this")
        check(hw.rowsForTest.isEmpty && hw.emptyTextForTest == "No Results" && hw.footerForTest == "0 pages", "no match says No Results")
        check(hw.lastAnnouncement == "No Results", "and VoiceOver hears No Results")
        type("")
        check(hw.lastAnnouncement == nil, "an empty field is read out as nothing")
        check(hw.emptyTextForTest == nil && hw.rowsForTest.count == 9, "clearing the search lists everything again")

        mgr.recordVisit(URL(string: "https://live.example/new"), title: "Live page", typed: false)
        after(HistoryWindowController.liveDelay + 0.4) { [self] in
            check(hw.rowsForTest.prefix(2) == ["header:Today", "page:Live page"], "a new visit shows up while the window is open (\(hw.rowsForTest.prefix(3)))")
            deleting()
        }
    }

    private func deleting() {
        select("Cart")
        hw.window?.makeFirstResponder(hw.table)
        if let e = key(51, "\u{7F}") { hw.table.keyDown(with: e) } // ⌫
        check(mgr.history.entries["https://shop.example/cart"] == nil && !hw.rowsForTest.contains("page:Cart"),
              "⌫ deletes the selected page from history")
        check(!hw.rowsForTest.contains("header:Yesterday"), "a day left empty loses its header (\(hw.rowsForTest))")
        let sel = hw.selectedEntries.map(\.title)
        check(sel == ["Weather"], "the selection moves to the next page (\(sel))")

        let before = controller.tabs.count
        select("Local page")
        if let e = key(36, "\r") { hw.table.keyDown(with: e) } // Return
        after(1.5) { [self] in
            check(controller.tabs.count == before + 1 && controller.current?.url?.absoluteString == "http://127.0.0.1:8820/other.html",
                  "Return opens the page in a new tab of the front window (\(controller.current?.url?.absoluteString ?? "none"))")
            hw.window?.makeKeyAndOrderFront(nil)
            behind { [self] in twoDeleted() }
        }
    }

    private func urls(of tabs: [Tab]) -> [String] { tabs.map { $0.url?.absoluteString ?? "-" } }

    private static let local = "http://127.0.0.1:8820/other.html", links = "http://127.0.0.1:8820/links.html"

    /// By address: a page that loads takes its own title in history.
    private func selectURLs(_ urls: [String]) -> Int {
        let rows = urls.compactMap { u in hw.rows.firstIndex { if case .page(let e) = $0 { return e.url == u }; return false } }
        hw.table.selectRowIndexes(IndexSet(rows), byExtendingSelection: false)
        return rows.count
    }

    /// ⌘-Return: behind the current tab, in list order; History stays up.
    private func behind(then next: @escaping () -> Void) {
        let front = controller.current
        let before = controller.tabs.count
        let at = controller.tabs.firstIndex { $0 === front } ?? -1
        let two = selectURLs([Self.local, Self.links])
        hw.window?.makeFirstResponder(hw.table)
        if let e = key(36, "\r", .command) { hw.table.keyDown(with: e) } // ⌘-Return
        after(1.5) { [self] in
            let added = Array(controller.tabs.dropFirst(at + 1).prefix(2))
            check(two == 2 && controller.tabs.count == before + 2 && controller.current === front
                  && urls(of: added) == ["http://127.0.0.1:8820/other.html", "http://127.0.0.1:8820/links.html"],
                  "⌘-Return opens the pages behind the current tab, in list order (\(urls(of: controller.tabs)))")
            // Headless, no window is key: the front of this app's windows is what tells.
            check(hw.window?.isVisible == true && NSApp.orderedWindows.first === hw.window,
                  "⌘-Return leaves the History window in front to pick more")

            _ = selectURLs([Self.links])
            if let e = key(36, "\r", [.command, .shift]) { hw.table.keyDown(with: e) } // ⇧⌘-Return
            after(1.0) { [self] in
                check(controller.tabs.count == before + 3 && controller.current !== front
                      && controller.current?.url?.absoluteString == "http://127.0.0.1:8820/links.html",
                      "⇧⌘-Return opens it in front (\(controller.current?.url?.absoluteString ?? "none"))")
                BrowserSettings.setSwitchToNewTabs(true, in: AppSettings.defaults)
                let shown = controller.current
                _ = selectURLs([Self.local])
                if let e = key(36, "\r", .command) { hw.table.keyDown(with: e) }
                BrowserSettings.setSwitchToNewTabs(false, in: AppSettings.defaults)
                after(1.0) { [self] in
                    check(controller.tabs.count == before + 4 && controller.current !== shown
                          && controller.current?.url?.absoluteString == "http://127.0.0.1:8820/other.html",
                          "with Switch to new tabs right away on, ⌘-Return opens it in front, as a ⌘-clicked link")
                    privateInFront(then: next)
                }
            }
        }
    }

    /// A private window in front: history pages still go to the normal window.
    /// ⌥ or ⌃ with ⌘ is a plain open, for a double-click as for Return.
    private func privateInFront(then next: @escaping () -> Void) {
        check(HistoryWindowController.disposition([.command, .option]) == .newTabs(foreground: true)
              && HistoryWindowController.disposition([.command, .control]) == .newTabs(foreground: true)
              && HistoryWindowController.disposition([.command, .capsLock]) == .newTabs(foreground: false),
              "⌥⌘ and ⌃⌘ are plain opens; Caps Lock doesn't matter")
        guard let app = NSApp.delegate as? AppDelegate else { return next() }
        let priv = BrowserWindowController(initialURL: nil, mode: .private)
        app.show(priv)
        let before = controller.tabs.count
        after(0.5) { [self] in
            hw.window?.makeKeyAndOrderFront(nil)
            _ = selectURLs([Self.links])
            hw.window?.makeFirstResponder(hw.table)
            if let e = key(36, "\r", .command) { hw.table.keyDown(with: e) }
            after(1.0) { [self] in
                check(priv.tabs.count == 1 && controller.tabs.count == before + 1,
                      "with a private window in front, ⌘-Return opens in the normal window, never the private one (\(priv.tabs.count), \(controller.tabs.count - before))")
                priv.window?.close()
                after(0.3) { [self] in newWindow(then: next) }
            }
        }
    }

    /// Open in New Window: one new window with just the picked pages.
    private func newWindow(then next: @escaping () -> Void) {
        let app = NSApp.delegate as? AppDelegate
        let windowsBefore = app?.windows.count ?? 0
        let tabsBefore = controller.tabs.count
        hw.window?.makeKeyAndOrderFront(nil)
        let item = hw.table.menu?.items.first { $0.action == #selector(HistoryWindowController.openInNewWindow(_:)) }
        check(item?.title == "Open in New Window", "the context menu has Open in New Window")
        let two = selectURLs([Self.links, Self.local])
        hw.openInNewWindow(nil)
        after(1.5) { [self] in
            let made = app?.windows.last
            check(two == 2 && (app?.windows.count ?? 0) == windowsBefore + 1 && made !== controller && controller.tabs.count == tabsBefore
                  && urls(of: made?.tabs ?? []) == ["http://127.0.0.1:8820/other.html", "http://127.0.0.1:8820/links.html"]
                  && made?.mode == .normal,
                  "Open in New Window: a new normal window with just those pages, no empty tab (\(urls(of: made?.tabs ?? [])))")
            // The front window with the tabs opened from History, for the record.
            let png = URL(fileURLWithPath: output.deletingPathExtension().path + "-tabs.png")
            SelfTest.writeWindowPNG(of: controller, to: png) { [self] error in
                print("historywindow-test: \(error == nil ? "wrote \(png.path)" : "screenshot failed")")
                made?.window?.close()
                after(0.3) { [self] in
                    hw.window?.makeKeyAndOrderFront(nil)
                    next()
                }
            }
        }
    }

    private func twoDeleted() {
        do {
            let two = ["Swift docs", "Morning news"].compactMap { hw.rowsForTest.firstIndex(of: "page:\($0)") }
            hw.table.selectRowIndexes(IndexSet(two), byExtendingSelection: false)
            if let e = key(51, "\u{7F}") { hw.table.keyDown(with: e) } // ⌫ on two pages: one removal, one save
            check(two.count == 2 && mgr.history.entries["https://docs.example/swift"] == nil && mgr.history.entries["https://news.example/today"] == nil
                  && !hw.rowsForTest.contains("page:Swift docs") && !hw.rowsForTest.contains("page:Morning news"),
                  "⌫ on several selected pages deletes them all (\(hw.rowsForTest))")
            closing()
        }
    }

    private func closing() {
        HistoryMenu.shared.showAllHistory(nil)
        type("swift")
        hw.window?.close()
        check(hw.rowsForTest.isEmpty && hw.field.stringValue.isEmpty, "closed, the window keeps no list and no search")
        HistoryMenu.shared.showAllHistory(nil)
        check(hw.rowsForTest.count >= 4 && hw.field.stringValue.isEmpty, "reopened, it lists everything again")
        HistoryMenu.clear(since: nil, websiteData: false)
        after(0.3) { [self] in
            check(hw.rowsForTest.isEmpty && hw.emptyTextForTest == "No History", "after Clear History it says No History (\(hw.rowsForTest))")
            hw.window?.contentView?.layoutSubtreeIfNeeded()
            shot("empty") { [self] in finish() }
        }
    }

    private func shot(_ name: String, then next: @escaping () -> Void) {
        let url = URL(fileURLWithPath: output.deletingPathExtension().path + "-\(name).png")
        // The table makes its row views on the next layout pass: give it one.
        after(0.5) { [self] in
            guard let view = hw.window?.contentView else { print("historywindow-test: screenshot failed"); return next() }
            view.layoutSubtreeIfNeeded()
            hw.window?.displayIfNeeded()
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { print("historywindow-test: screenshot failed"); return next() }
            let size = view.bounds.size
            let final = NSImage(size: size)
            view.effectiveAppearance.performAsCurrentDrawingAppearance {
                view.cacheDisplay(in: view.bounds, to: rep)
                final.lockFocus()
                NSColor.windowBackgroundColor.setFill()
                NSRect(origin: .zero, size: size).fill()
                if let cg = rep.cgImage { NSImage(cgImage: cg, size: size).draw(in: NSRect(origin: .zero, size: size)) }
                final.unlockFocus()
            }
            do {
                guard let tiff = final.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else {
                    throw NSError(domain: "zerosoft", code: 4)
                }
                try png.write(to: url)
                print("historywindow-test: wrote \(url.path)")
            } catch { print("historywindow-test: screenshot failed \(error)") }
            next()
        }
    }

    private func finish() {
        print("historywindow-test: \(failures == 0 ? "ALL PASS" : "\(failures) FAILED")")
        let code: Int32 = failures == 0 ? 0 : 1
        DispatchQueue.main.async { exit(code) }
    }

    private func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }
}
