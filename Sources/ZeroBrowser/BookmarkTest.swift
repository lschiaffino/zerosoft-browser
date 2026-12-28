import AppKit
import BrowserCore
import WebKit

/// `ZeroBrowser --bookmarks-file tmp.json --bookmark-test out.png http://127.0.0.1:PORT/index.html`
/// (serve Tests/BookmarkPages). Drives ⌘D through the same key path as a
/// person, the popover (rename, Escape, Remove), the Bookmarks menu and the
/// file; screenshots the popover and the menu's items. Prints PASS/FAIL per
/// check, exits 0 only if all pass.
final class BookmarkTest {
    let controller: BrowserWindowController
    let output: URL
    let page: URL
    private var failures = 0
    private let mgr = BookmarkManager.shared

    init(controller: BrowserWindowController, output: URL, page: URL) {
        self.controller = controller
        self.output = output
        self.page = TestPages.fresh(page)
    }

    private func check(_ ok: Bool, _ name: String) {
        print("bookmark-test: \(ok ? "PASS" : "FAIL") \(name)")
        if !ok { failures += 1 }
    }

    private var star: NSButton { controller.bookmarkButton }
    private var starFilled: Bool { star.contentTintColor != nil }
    private var host: String { "\(page.host ?? ""):\(page.port ?? 80)" }

    /// A key event through NSApp.sendEvent, the path real typing takes (key
    /// monitors, then the window and its first responder).
    /// `consumed`: whether an earlier stage took the event (then it is not
    /// delivered again).
    private func send(_ chars: String, keyCode: UInt16, mods: NSEvent.ModifierFlags, to window: NSWindow?,
                      consumed: () -> Bool = { false }) {
        guard let window, let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: ProcessInfo.processInfo.systemUptime,
                                                   windowNumber: window.windowNumber, context: nil,
                                                   characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: keyCode) else { return }
        NSApp.sendEvent(e)
        if NSApp.keyWindow !== window, !consumed() {
            // No key window in a headless session: AppKit drops key events
            // after the monitors. Deliver as the window would.
            if !window.performKeyEquivalent(with: e) { window.firstResponder?.keyDown(with: e) }
        }
    }

    private func commandD() {
        let before = (mgr.bookmarks.count, controller.bookmarkPopoverForTest != nil)
        send("d", keyCode: 2, mods: .command, to: controller.window) { [self] in
            (mgr.bookmarks.count, controller.bookmarkPopoverForTest != nil) != before
        }
    }

    func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in
            print("bookmark-test: FAIL timed out"); self?.failures += 1; self?.finish()
        }
        check(mgr.loaded && mgr.bookmarks.isEmpty, "starts with an empty bookmarks file")
        check(star.isHidden, "no star on the start page")
        let before = mgr.bookmarks.count
        commandD()
        check(mgr.bookmarks.count == before && controller.bookmarkPopoverForTest == nil, "⌘D on the start page saves nothing")
        load(page) { [self] in addWithKey() }
    }

    private func addWithKey() {
        check(!star.isHidden && !starFilled, "empty star on a web page")
        guard let wv = controller.current?.liveWebView else { return finish() }
        controller.window?.makeFirstResponder(wv)
        // Control: the same path delivers ⌘K to the page, so the ⌘D check below can fail.
        send("k", keyCode: 40, mods: .command, to: controller.window)
        after(0.4) { [self] in
            wv.evaluateJavaScript("JSON.stringify(seenKeys)") { [self] v, _ in
                let seen = v as? String ?? "?"
                check(seen.contains("cmd+k"), "control: the page sees ⌘K sent the same way (saw \(seen))")
                wv.evaluateJavaScript("seenKeys = []; true") { [self] _, _ in
                    controller.window?.makeFirstResponder(wv)
                    commandD()
                    after(0.4) { [self] in addedWithKey(wv) }
                }
            }
        }
    }

    private func addedWithKey(_ wv: WKWebView) {
        let b = mgr.bookmark(for: page)
        check(b != nil, "⌘D saves the page")
        check(b?.title == "PayPal — Log in", "named after the page title (got \(b?.title ?? "nil"))")
        check(b?.host == host, "host is the real site \(host) (got \(b?.host ?? "nil"))")
        check(starFilled, "star filled after ⌘D")
        let pop = controller.bookmarkPopoverForTest
        check(pop != nil, "popover open under the star")
        check(pop?.nameField.stringValue == "PayPal — Log in", "popover shows the name to edit")
        wv.evaluateJavaScript("JSON.stringify(seenKeys)") { [self] v, _ in
            check((v as? String) == "[]", "the page never saw ⌘D (saw \(v as? String ?? "?"))")
            shoot(suffix: "-popover") { [self] in rename() }
        }
    }

    private func rename() {
        guard let pop = controller.bookmarkPopoverForTest, let id = mgr.bookmark(for: page)?.id else { check(false, "popover still open"); return finish() }
        // Escape (a real key event to the popover's window) keeps the old name.
        pop.nameField.stringValue = "Typed then cancelled"
        pop.nameField.window?.makeFirstResponder(pop.nameField)
        send("\u{1b}", keyCode: 53, mods: [], to: pop.nameField.window) { !pop.popover.isShown }
        after(0.5) { [self] in
            check(mgr.bookmarks.bookmark(id: id)?.title == "PayPal — Log in", "Escape keeps the name")
            check(controller.bookmarkPopoverForTest == nil, "Escape closes the popover")
            controller.bookmarkPage(nil)
            after(0.5) { [self] in
                guard let pop = controller.bookmarkPopoverForTest else { check(false, "⌘D on a saved page reopens the popover"); return finish() }
                check(mgr.bookmarks.count == 1, "⌘D on a saved page doesn't add a second one")
                pop.nameField.stringValue = "Local test page"
                pop.nameField.window?.makeFirstResponder(pop.nameField)
                send("\r", keyCode: 36, mods: [], to: pop.nameField.window) { !pop.popover.isShown }
                after(0.5) { [self] in
                    check(mgr.bookmarks.bookmark(id: id)?.title == "Local test page", "Return saves the new name")
                    check(controller.bookmarkPopoverForTest == nil, "Return closes the popover")
                    menu()
                }
            }
        }
    }

    private func menu() {
        let menu = BookmarksMenu.shared.build()
        BookmarksMenu.shared.menuNeedsUpdate(menu)
        check(menu.items.first?.title == "Edit Bookmark…", "menu offers Edit Bookmark on a saved page")
        BookmarksMenu.shared.menuWillOpen(menu)
        let item = menu.items.last
        check(item?.title.hasPrefix("Local test page") == true, "menu item uses the name (got \(menu.items.map(\.title)))")
        check(item?.attributedTitle?.string.hasSuffix(host) == true, "menu item shows the real host (\(item?.attributedTitle?.string ?? "nil"))")
        // Another page: empty star; picking the bookmark comes back.
        load(page.deletingLastPathComponent().appendingPathComponent("other.html")) { [self] in
            check(!starFilled, "star empty on a page that isn't saved")
            let menu2 = BookmarksMenu.shared.build()
            BookmarksMenu.shared.menuNeedsUpdate(menu2)
            check(menu2.items.first?.title == "Bookmark This Page…", "menu offers Bookmark This Page elsewhere")
            guard let item else { return finish() }
            whenLoaded { [self] in
                check(controller.current?.url == page && starFilled, "picking the bookmark opens it in this tab")
                remove()
            }
            BookmarksMenu.shared.openBookmark(item)
        }
    }

    private func remove() {
        controller.bookmarkPage(nil)
        after(0.4) { [self] in
            guard let pop = controller.bookmarkPopoverForTest else { check(false, "popover for remove"); return finish() }
            // Escape with focus off the name field (on the popover itself) keeps the name too.
            pop.nameField.stringValue = "Should not stick"
            pop.nameField.window?.makeFirstResponder(nil)
            // Through the event queue, so it is NSApp.currentEvent as a real key press is.
            if let w = pop.nameField.window, let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                                       windowNumber: w.windowNumber, context: nil, characters: "\u{1b}",
                                                                       charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53) {
                NSApp.postEvent(e, atStart: false)
            }
            after(0.4) { [self] in
                check(mgr.bookmark(for: page)?.title == "Local test page" && controller.bookmarkPopoverForTest == nil,
                      "Escape away from the field closes and keeps the name (got \(mgr.bookmark(for: page)?.title ?? "nil"))")
                controller.bookmarkPage(nil)
                after(0.4) { [self] in removeNow() }
            }
        }
    }

    private func removeNow() {
        do {
            guard let pop = controller.bookmarkPopoverForTest else { check(false, "popover for remove"); return finish() }
            pop.removeBookmark(nil)
            after(0.4) { [self] in
                check(mgr.bookmarks.isEmpty && !starFilled, "Remove deletes it and empties the star")
                controller.bookmarkPage(nil)
                controller.bookmarkPopoverForTest?.done(nil)
                check(mgr.bookmarks.count == 1 && starFilled, "⌘D saves it again")
                secrets()
            }
        }
    }

    /// A page whose address carries a token: the star still fills, the file never has it.
    private func secrets() {
        var c = URLComponents(url: page.deletingLastPathComponent().appendingPathComponent("other.html"), resolvingAgainstBaseURL: false)!
        c.query = "token=SECRET123&view=2"
        load(c.url!) { [self] in
            controller.bookmarkPage(nil)
            controller.bookmarkPopoverForTest?.done(nil)
            check(starFilled, "page with a token in its address shows as saved")
            check(mgr.bookmarks.count == 2, "two bookmarks now")
            mgr.flush()
            after(0.3) { [self] in
                guard let i = CommandLine.arguments.firstIndex(of: "--bookmarks-file") else { check(false, "--bookmarks-file given"); return finish() }
                let path = CommandLine.arguments[i + 1]
                let text = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
                let perms = (try? FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int) ?? nil
                check(text.contains("view=2") && text.contains("index.html"), "file has both bookmarks")
                check(!text.contains("SECRET123"), "file never has the token")
                check(perms == 0o600, "file is 0600 (got \(String(perms ?? 0, radix: 8)))")
                addressBar()
            }
        }
    }

    /// Typing in the address bar suggests bookmarks, here with history off
    /// (test mode keeps none): saved pages are found by name or address.
    private func addressBar() {
        load(page.deletingLastPathComponent().appendingPathComponent("other.html")) { [self] in
            let field = controller.addressFieldForTest
            controller.window?.makeFirstResponder(field)
            field.stringValue = ""
            guard let editor = field.currentEditor() as? NSTextView else { check(false, "address field editing"); return finish() }
            for ch in "paypal" { editor.insertText(String(ch), replacementRange: editor.selectedRange()) }
            let rows = controller.suggestions.rows
            let first: Bookmark? = { if case .bookmark(let b)? = rows.first { return b } else { return nil } }()
            check(!HistoryManager.shared.enabled, "history is off in this test")
            check(first?.title == "PayPal — Log in", "typing a bookmark's name suggests it first (rows: \(rows.count))")
            check(rows.last == .search("paypal"), "the search row is still last")
            shoot(suffix: "-suggestions") { [self] in
                editor.doCommand(by: #selector(NSResponder.moveDown(_:)))
                // ⇧⌫ forgets history pages, never a bookmark.
                let count = mgr.bookmarks.count
                let highlighted: Bool = { if case .bookmark? = controller.suggestions.selectedRow { return true } else { return false } }()
                check(highlighted, "↓ highlights the bookmark row")
                check(!controller.forgetHighlightedSuggestion() && mgr.bookmarks.count == count, "⇧⌫ on a bookmark row doesn't delete the bookmark")
                field.stringValue = ""
                for ch in "\(page.port ?? 80)/index" { editor.insertText(String(ch), replacementRange: editor.selectedRange()) }
                let byAddress: Bookmark? = { if case .bookmark(let b)? = controller.suggestions.rows.first { return b } else { return nil } }()
                check(byAddress?.url == page.absoluteString, "typing part of the address finds it too")
                editor.doCommand(by: #selector(NSResponder.moveDown(_:)))
                whenLoaded { [self] in
                    check(controller.current?.url == page, "Return on the bookmark row opens it")
                    menuShot()
                }
                _ = controller.control(field, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:)))
            }
        }
    }

    /// The menu items rendered into a panel, for the screenshot.
    private func menuShot() {
        load(page) { [self] in
            let menu = BookmarksMenu.shared.build()
            BookmarksMenu.shared.menuNeedsUpdate(menu)
            BookmarksMenu.shared.menuWillOpen(menu)
            let stack = NSStackView(views: menu.items.compactMap { item -> NSView? in
                guard let t = item.attributedTitle ?? (item.title.isEmpty ? nil : NSAttributedString(string: item.title)) else { return nil }
                let l = NSTextField(labelWithAttributedString: t)
                return l
            })
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.edgeInsets = NSEdgeInsets(top: 10, left: 14, bottom: 10, right: 14)
            stack.wantsLayer = true
            stack.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
            stack.layer?.borderColor = NSColor.separatorColor.cgColor
            stack.layer?.borderWidth = 1
            stack.layer?.cornerRadius = 8
            controller.webContainer.addSubview(stack)
            stack.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                stack.topAnchor.constraint(equalTo: controller.webContainer.topAnchor, constant: 8),
                stack.trailingAnchor.constraint(equalTo: controller.webContainer.trailingAnchor, constant: -60),
            ])
            shoot(suffix: "-menu") { [self] in
                stack.removeFromSuperview()
                barToggle()
            }
        }
    }

    // MARK: Bookmarks bar

    private var bar: BookmarksBarView { controller.bookmarksBar }
    private var realSetting: Bool?

    /// ⇧⌘B through the real key path: shows the bar, the page never sees it.
    private func barToggle() {
        check(bar.isHidden, "the bookmarks bar starts hidden")
        realSetting = UserDefaults.standard.object(forKey: BookmarksBarSetting.key) as? Bool
        let item = NSMenuItem(title: "", action: #selector(BrowserWindowController.toggleBookmarksBar(_:)), keyEquivalent: "")
        _ = controller.validateMenuItem(item)
        check(item.title == "Show Bookmarks Bar", "View menu says Show Bookmarks Bar (\(item.title))")
        guard let wv = controller.current?.liveWebView else { return finish() }
        wv.evaluateJavaScript("seenKeys = []; true") { [self] _, _ in
            controller.window?.makeFirstResponder(wv)
            send("B", keyCode: 11, mods: [.command, .shift], to: controller.window) { !self.bar.isHidden }
            after(0.4) { [self] in
                check(!bar.isHidden && bar.frame.height == BookmarksBarView.height, "⇧⌘B shows the bar (h \(bar.frame.height))")
                _ = controller.validateMenuItem(item)
                check(item.title == "Hide Bookmarks Bar", "and the menu then says Hide Bookmarks Bar")
                wv.evaluateJavaScript("JSON.stringify(seenKeys)") { [self] v, _ in
                    check((v as? String) == "[]", "the page never saw ⇧⌘B (saw \(v as? String ?? "?"))")
                    barContents()
                }
            }
        }
    }

    /// Many bookmarks: as many buttons as fit, the rest under » with their sites.
    private func barContents() {
        for i in 1...40 {
            _ = mgr.add(URL(string: "http://127.0.0.1:\(page.port ?? 80)/index.html?n=\(i)"), title: "Saved page number \(i)")
        }
        after(0.5) { [self] in
            controller.window?.contentView?.layoutSubtreeIfNeeded()
            let total = mgr.bookmarks.count
            let shown = bar.visibleButtonsForTest
            check(!shown.isEmpty && shown.count < total, "some bookmarks fit on the bar (\(shown.count) of \(total))")
            check(shown.allSatisfy { $0.frame.maxX <= bar.chevron.frame.minX }, "no button runs under the » button")
            check(!bar.chevron.isHidden, "» shows when some don't fit")
            let overflow = bar.overflowItemsForTest
            check(overflow.count == total - shown.count, "» lists every other bookmark (\(overflow.count))")
            check(overflow.first?.attributedTitle?.string.contains(host) == true, "» items show the real site")
            check(shown.first?.title == "PayPal — Log in", "the first button is the first bookmark (\(shown.first?.title ?? "-"))")
            check(shown.first?.toolTip?.hasPrefix("\(host): ") == true, "its tooltip leads with the real site (\(shown.first?.toolTip ?? "-"))")
            shoot(suffix: "-bar") { [self] in barOpen() }
        }
    }

    /// Click opens in this tab; Delete from the context menu removes it.
    private func barOpen() {
        guard let second = bar.visibleButtonsForTest.dropFirst().first, let id = (second as? BookmarkBarButton)?.bookmarkID,
              let target = mgr.bookmarks.bookmark(id: id) else { check(false, "a second button"); return finish() }
        whenLoaded { [self] in
            check(controller.current?.url?.absoluteString == target.url, "clicking a button opens it here (\(controller.current?.url?.absoluteString ?? "-"))")
            let tabsBefore = controller.tabs.count
            if let item = bar.contextMenu(for: id).items.first(where: { $0.title == "Open in New Tab" }) {
                bar.openInNewTab(item)
            }
            after(0.5) { [self] in
                check(controller.tabs.count == tabsBefore + 1, "Open in New Tab opens a tab")
                check(controller.current?.url?.absoluteString == target.url, "and leaves this one in front")
                let count = mgr.bookmarks.count
                if let del = bar.contextMenu(for: id).items.first(where: { $0.title == "Delete" }) { bar.delete(del) }
                after(0.5) { [self] in
                    check(mgr.bookmarks.count == count - 1 && mgr.bookmarks.bookmark(id: id) == nil, "Delete removes the bookmark")
                    check(!bar.visibleButtonsForTest.contains { ($0 as? BookmarkBarButton)?.bookmarkID == id }, "and its button")
                    barHide()
                }
            }
        }
        second.performClick(nil)
    }

    private func barHide() {
        controller.toggleBookmarksBar(nil)
        after(0.3) { [self] in
            check(bar.isHidden, "Hide Bookmarks Bar hides it")
            check(UserDefaults.standard.object(forKey: BookmarksBarSetting.key) as? Bool == realSetting,
                  "a test never writes the setting to the real defaults")
            for b in mgr.bookmarks.items { mgr.remove(b.id) }
            controller.toggleBookmarksBar(nil)
            after(0.3) { [self] in
                check(bar.isEmptyNoteShown && bar.visibleButtonsForTest.isEmpty, "no bookmarks: the bar says how to add one")
                shoot(suffix: "-bar-empty") { [self] in finish() }
            }
        }
    }

    private func finish() {
        print("bookmark-test: \(failures == 0 ? "ALL PASS" : "\(failures) FAILED")")
        let code: Int32 = failures == 0 ? 0 : 1
        DispatchQueue.main.async { exit(code) }
    }

    // MARK: Helpers

    private func shoot(suffix: String, then: @escaping () -> Void) {
        let base = output.deletingPathExtension().path
        let url = URL(fileURLWithPath: base + suffix + ".png")
        SelfTest.writeWindowPNG(of: controller, to: url) { error in
            if let error { print("bookmark-test: screenshot failed \(error)") } else { print("bookmark-test: wrote \(url.path)") }
            then()
        }
    }

    private func whenLoaded(_ then: @escaping () -> Void) {
        var done = false
        controller.onFinishLoad = { [weak self] _ in
            guard !done else { return }
            done = true
            self?.controller.onFinishLoad = nil
            self?.after(0.3, then)
        }
    }

    private func load(_ url: URL, then: @escaping () -> Void) {
        whenLoaded(then)
        controller.open(url, typed: true)
    }

    private func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }
}
