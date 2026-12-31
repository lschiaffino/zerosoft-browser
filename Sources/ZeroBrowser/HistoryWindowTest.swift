import AppKit
import BrowserCore

/// `ZeroBrowser --history-file tmp.json --historywindow-test out.png` (serve Tests/PinPages on 8820): seeds a
/// throwaway history and checks Show All History (⌘Y): pages newest first
/// under Today / Yesterday / a date; the search field filters as the address
/// bar does, with "No Results"; a new visit shows up live; ⌫ deletes the
/// selected page from history; Return opens it in a new tab of the front
/// window; closing the window drops its list. Screenshots the window.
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

    private func key(_ code: UInt16, _ chars: String) -> NSEvent? {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: hw.window?.windowNumber ?? 0,
                         context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)
    }

    private func seeded() {
        mgr.clear(since: nil)
        // An hour-old visit could fall on yesterday right after midnight: all "today" visits are now.
        seed("https://shop.example/cart", "Cart", daysAgo: 1)
        seed("https://www.weather.example/", "Weather", daysAgo: 3)
        seed("http://127.0.0.1:8820/other.html", "Local page", daysAgo: 0)
        seed("https://news.example/today", "Morning news", daysAgo: 0)
        seed("https://docs.example/swift", "Swift docs", daysAgo: 0)

        let item = HistoryMenu().build().items.first { $0.title == "Show All History" }
        check(item?.keyEquivalent == "y" && item?.keyEquivalentModifierMask == .command, "History ▸ Show All History is ⌘Y")
        HistoryMenu.shared.showAllHistory(nil)
        check(hw.window?.isVisible == true && hw.window?.firstResponder === hw.field.currentEditor(), "⌘Y shows the History window, typing goes to its search field")
        let rows = hw.rowsForTest
        let third = HistoryList.title(of: Calendar.current.startOfDay(for: Date().addingTimeInterval(-3 * 86_400)), now: Date())
        let expected = ["header:Today", "page:Swift docs", "page:Morning news", "page:Local page",
                        "header:Yesterday", "page:Cart", "header:\(third)", "page:Weather"]
        check(rows == expected, "newest first, under Today, Yesterday and the date (\(rows))")
        check(hw.footerForTest == "5 pages" && hw.emptyTextForTest == nil, "the footer counts the pages (\(hw.footerForTest))")

        hw.window?.contentView?.layoutSubtreeIfNeeded()
        shot("list") { [self] in searching() }
    }

    private func searching() {
        type("cart")
        check(hw.rowsForTest == ["header:Yesterday", "page:Cart"], "search filters by title or address (\(hw.rowsForTest))")
        type("https://www.weather")
        check(hw.rowsForTest.count == 2 && hw.rowsForTest.last == "page:Weather", "scheme and www. are ignored, as in the address bar (\(hw.rowsForTest))")
        type("nothing-like-this")
        check(hw.rowsForTest.isEmpty && hw.emptyTextForTest == "No Results" && hw.footerForTest == "0 pages", "no match says No Results")
        type("")
        check(hw.emptyTextForTest == nil && hw.rowsForTest.count == 8, "clearing the search lists everything again")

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
