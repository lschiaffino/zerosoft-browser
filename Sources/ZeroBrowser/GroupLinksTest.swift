import AppKit
import BrowserCore

/// `ZeroBrowser --grouplinks-test out.png http://127.0.0.1:PORT/links.html`
/// (serve Tests/GroupLinkPages). Real clicks in a grouped tab: a
/// target=_blank link and ⌘-clicks open tabs that join the tab's group,
/// also from its last tab and at the seam with the next group (never the
/// neighbour's); a pop-up from a tab not in front doesn't open a collapsed
/// group; an ungrouped tab's links stay ungrouped; ⌘T opens outside the group;
/// the chip's New Tab in Group; the chip from the keyboard (focus, Space /
/// Return, focus kept) and VoiceOver's count of shown tabs. Writes -strip.png, -newtab.png and -keyboard.png. Prints PASS/FAIL, exits 0 only if all pass.
final class GroupLinksTest {
    let controller: BrowserWindowController
    let output: URL
    let page: URL
    private var failures = 0

    init(controller: BrowserWindowController, output: URL, page: URL) {
        self.controller = controller
        self.output = output
        self.page = page
    }

    private func check(_ ok: Bool, _ name: String) {
        print("grouplinks-test: \(ok ? "PASS" : "FAIL") \(name)")
        if !ok { failures += 1 }
    }

    private func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }

    private func index(_ t: Tab?) -> Int { t.flatMap { t in controller.tabs.firstIndex { $0 === t } } ?? -1 }

    /// Waits until the window has `count` tabs (a click's new tab), then goes on.
    private func waitForTabs(_ count: Int, _ name: String, tries: Int = 40, then: @escaping () -> Void) {
        if controller.tabs.count >= count { return after(0.3, then) }
        guard tries > 0 else { check(false, "\(name): no new tab (\(controller.tabs.count) tabs)"); return finish() }
        after(0.1) { [self] in waitForTabs(count, name, tries: tries - 1, then: then) }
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

    func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) { [weak self] in
            print("grouplinks-test: FAIL timed out"); self?.failures += 1; self?.finish()
        }
        waitForBlocker(tries: 100) { [self] in
            load(page) { [self] in
                guard let a = controller.current else { return finish() }
                // B: an ungrouped tab with the same page, after A.
                controller.makeTab(selecting: true)
                load(page) { [self] in
                    guard let b = controller.current, b !== a else { return finish() }
                    controller.select(a)
                    guard let g = controller.addToNewGroup(a) else { check(false, "a group for A"); return finish() }
                    controller.renameGroup(g, to: "Research")
                    after(0.3) { [self] in blankLink(a, b, g) }
                }
            }
        }
    }

    private func waitForBlocker(tries: Int, then: @escaping () -> Void) {
        if ContentBlocker.shared.isReady || tries == 0 { return then() }
        after(0.1) { [self] in waitForBlocker(tries: tries - 1, then: then) }
    }

    /// The one tab that wasn't in `before`.
    private func newTab(since before: Set<ObjectIdentifier>) -> Tab? {
        let new = controller.tabs.filter { !before.contains(ObjectIdentifier($0)) }
        return new.count == 1 ? new[0] : nil
    }

    private var ids: Set<ObjectIdentifier> { Set(controller.tabs.map(ObjectIdentifier.init)) }

    /// [A(g), B]: a target=_blank link from the group's only (so last) tab.
    private func blankLink(_ a: Tab, _ b: Tab, _ g: UUID) {
        let before = ids
        click("blank", flags: [])
        waitForTabs(3, "target=_blank") { [self] in
            guard let l1 = newTab(since: before) else { check(false, "one new tab"); return finish() }
            check(index(l1) == 1 && l1.groupID == g, "a target=_blank link from the group's last tab opens in the group (index \(index(l1)), \(l1.groupID == g))")
            // Closed again, so the ⌘-clicks below line up from A up to B.
            controller.close(l1, remember: false)
            controller.select(a)
            after(0.5) { [self] in commandClicks(a, b, g) }
        }
    }

    /// ⌘-clicks from A (in front): behind it, in click order, all in the group.
    private func commandClicks(_ a: Tab, _ b: Tab, _ g: UUID) {
        let before1 = ids
        click("plain", flags: .command)
        waitForTabs(before1.count + 1, "⌘-click") { [self] in
            guard let first = newTab(since: before1) else { check(false, "one tab per ⌘-click"); return finish() }
            let before2 = ids
            click("plain", flags: .command)
            waitForTabs(before2.count + 1, "second ⌘-click") { [self] in
                guard let second = newTab(since: before2) else { check(false, "one tab per second ⌘-click"); return finish() }
                check(controller.current === a, "⌘-click leaves A in front")
                check(first.groupID == g && second.groupID == g, "⌘-clicked links join the group")
                check(index(first) == 1 && index(second) == 2, "in click order, after A (\(index(first)), \(index(second)))")
                check(index(b) == 3 && b.groupID == nil, "B still after the group, ungrouped")
                seam(a, b, g)
            }
        }
    }

    /// [A L1 L2 (g) | B (h)]: the next ⌘-click lands at the seam of the two groups and joins A's.
    private func seam(_ a: Tab, _ b: Tab, _ g: UUID) {
        guard let h = controller.addToNewGroup(b) else { check(false, "a group for B"); return finish() }
        let before = ids
        click("plain", flags: .command)
        waitForTabs(before.count + 1, "seam ⌘-click") { [self] in
            guard let t = newTab(since: before) else { check(false, "one tab from the seam ⌘-click"); return finish() }
            check(index(t) == index(b) - 1 && t.groupID == g && b.groupID == h,
                  "a link landing between two groups joins its opener's group, not the neighbour's (index \(index(t)), B \(index(b)))")
            shoot("-strip") { [self] in quietPopup(a, b, g, h) }
        }
    }

    /// A page's pop-up from a tab not in front (no click: a site allowed
    /// pop-ups) joins a collapsed group without opening it; from the tab in
    /// front it opens it.
    private func quietPopup(_ a: Tab, _ b: Tab, _ g: UUID, _ h: UUID) {
        controller.select(b)
        controller.setGroupCollapsed(g, true)
        guard let last = controller.tabs.lastIndex(where: { $0.groupID == g }) else { return finish() }
        let t = controller.makeTab(selecting: false, at: last + 1, openedFrom: a)
        check(t.groupID == g && controller.tabGroups[g]?.collapsed == true, "a pop-up from a tab not in front stays in the collapsed group, closed")
        controller.close(t, remember: false)
        controller.select(a)
        let t2 = controller.makeTab(selecting: false, at: (controller.tabs.lastIndex { $0.groupID == g } ?? 0) + 1, openedFrom: a)
        check(t2.groupID == g && controller.tabGroups[g]?.collapsed == false, "one from the tab in front opens it, so the tab is seen")
        controller.close(t2, remember: false)
        let t3 = controller.makeTab(selecting: false, at: 1, passingThrough: true)
        check(t3.groupID == nil, "a tab on its way to a new window joins no group")
        controller.close(t3, remember: false)
        after(0.3) { [self] in ungroupedOpener(a, b, h) }
    }

    /// B ungrouped, right after A's group: its links stay ungrouped.
    private func ungroupedOpener(_ a: Tab, _ b: Tab, _ h: UUID) {
        controller.ungroup(h)
        controller.select(b)
        after(0.5) { [self] in
            let before = ids
            click("plain", flags: .command)
            waitForTabs(before.count + 1, "⌘-click from B") { [self] in
                let t = newTab(since: before)
                check(t != nil && t?.groupID == nil && index(t) == index(b) + 1, "a link from an ungrouped tab stays ungrouped")
                // ⌘T from a tab in a group at the strip's end: after it, outside the group (as in Chrome).
                guard let t, let k = controller.addToNewGroup(t) else { return finish() }
                controller.select(t)
                let n = controller.addTab(url: nil)
                check(index(n) == controller.tabs.count - 1 && n.groupID == nil && t.groupID == k,
                      "⌘T from a tab in the last group opens after it, outside the group")
                newTabInGroup(a, k)
            }
        }
    }

    /// The chip's New Tab in Group: after the group's last tab, in front,
    /// the address field focused; a collapsed group opens; a group at the
    /// strip's end gets it at the end.
    private func newTabInGroup(_ a: Tab, _ k: UUID) {
        guard let g = a.groupID else { check(false, "A still grouped"); return finish() }
        controller.setGroupCollapsed(g, true)
        let menu = controller.groupMenu(for: g)
        check(menu.items.count > 1 && menu.items[1].title == "New Tab in Group", "the chip's menu has New Tab in Group, after Collapse/Expand")
        guard let item = menu.items.first(where: { $0.title == "New Tab in Group" }), let action = item.action,
              let last = controller.tabs.lastIndex(where: { $0.groupID == g }) else { return finish() }
        // Focus on the page first (⌘T left it in the address field).
        controller.window?.makeFirstResponder(controller.current?.liveWebView)
        check(!((controller.window?.firstResponder as? NSTextView)?.delegate === controller.addressFieldForTest), "the page has focus before")
        let before = ids
        NSApp.sendAction(action, to: item.target, from: item)
        guard let t = newTab(since: before) else { check(false, "New Tab in Group opens one tab"); return finish() }
        check(index(t) == last + 1 && t.groupID == g && controller.current === t,
              "New Tab in Group: after the group's last tab, in it, in front (index \(index(t)), last was \(last))")
        check(controller.tabGroups[g]?.collapsed == false, "a collapsed group opens for it")
        let editor = controller.window?.firstResponder as? NSTextView
        check(editor?.delegate === controller.addressFieldForTest, "the address field is ready to type in, as after ⌘T")
        check(t.showsStartPage, "it's a new tab (the start page)")
        // k's tab, then the ⌘T tab (ungrouped): the new one goes between them, in k.
        guard let kLast = controller.tabs.lastIndex(where: { $0.groupID == k }), kLast + 1 < controller.tabs.count,
              controller.tabs[kLast + 1].groupID == nil else { check(false, "group k before an ungrouped tab"); return finish() }
        guard let t2 = controller.newTab(inGroup: k) else { check(false, "New Tab in Group for group k"); return finish() }
        check(index(t2) == kLast + 1 && t2.groupID == k && controller.tabs[kLast + 2].groupID == nil,
              "at a group's edge before an ungrouped tab: in the group, the next tab stays out")
        controller.select(t)
        after(0.5) { [self] in shoot("-newtab") { [self] in chipKeyboard(g) } }
    }

    private func chip(_ g: UUID) -> TabGroupChip? {
        controller.tabStripView.subviews.lazy.compactMap { $0 as? TabGroupChip }.first { $0.id == g }
    }

    /// A key press through the window (key equivalents first, then the
    /// first responder), as a real one goes.
    private func key(_ code: UInt16, _ chars: String, _ flags: NSEvent.ModifierFlags = [], held: Bool = false) {
        guard let w = controller.window, let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                                                 timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber,
                                                                 context: nil, characters: chars, charactersIgnoringModifiers: chars,
                                                                 isARepeat: held, keyCode: code) else { return }
        w.sendEvent(e)
    }

    /// Full Keyboard Access on the chip: it takes focus, Space and Return
    /// collapse / expand it and focus stays on the rebuilt chip; VoiceOver's
    /// "tab i of N" counts only the tabs shown.
    private func chipKeyboard(_ g: UUID) {
        TabGroupChip.focusableForTest = true
        // A tab outside the group in front, so collapsing hides all of the
        // group's tabs: a loaded page, not a new tab (its start page focuses
        // the address field as it loads, which would race the chip's focus).
        if let out = controller.tabs.last(where: { $0.groupID == nil && !$0.showsStartPage }) { controller.select(out) }
        guard let c = chip(g), let w = controller.window else { check(false, "the group's chip"); return finish() }
        check(c.canBecomeKeyView && w.makeFirstResponder(c) && w.firstResponder === c, "the chip takes keyboard focus")
        key(49, " ", .shift)
        key(49, " ", .option)
        check(controller.tabGroups[g]?.collapsed == false && w.firstResponder === c, "⇧Space and ⌥Space leave it alone")
        key(49, " ")
        let c2 = chip(g)
        check(controller.tabGroups[g]?.collapsed == true && c2 != nil && c2 !== c && w.firstResponder === c2,
              "Space collapses the group, and focus is on the rebuilt chip")
        // The tab in front (not in g) is counted among the shown tabs only.
        if let front = controller.current, front.groupID != g {
            let shown = controller.hiddenTabs().filter { !$0 }.count
            let text = controller.placeAnnouncement(of: front) ?? ""
            let i = controller.tabs.firstIndex { $0 === front } ?? 0
            let hiddenBefore = controller.hiddenTabs()[..<i].filter { $0 }.count
            check(shown < controller.tabs.count && text.hasSuffix("tab \(i + 1 - hiddenBefore) of \(shown)"),
                  "VoiceOver counts only shown tabs (\(text); \(controller.tabs.count) in all)")
        } else {
            check(false, "a tab outside the group in front")
        }
        shoot("-keyboard") { [self] in
            key(49, " ", held: true)
            check(controller.tabGroups[g]?.collapsed == true, "a held key's repeats don't toggle it again")
            let before = w.firstResponder
            key(36, "\r")
            check(controller.tabGroups[g]?.collapsed == false && w.firstResponder === chip(g),
                  "Return expands it again, focus kept (collapsed \(controller.tabGroups[g]?.collapsed == true), before \(before.map { String(describing: type(of: $0)) } ?? "nil") on chip \(before === chip(g)), now \(w.firstResponder.map { String(describing: type(of: $0)) } ?? "nil"))")
            w.makeFirstResponder(nil)
            TabGroupChip.focusableForTest = false
            finish()
        }
    }

    /// A real click on the element, straight to the web view (WebKit sees a
    /// user gesture with these modifier flags).
    private func click(_ id: String, flags: NSEvent.ModifierFlags) {
        guard let wv = controller.current?.liveWebView, let window = controller.window else { return }
        let js = "(() => { const r = document.getElementById('\(id)').getBoundingClientRect(); return [r.x + Math.min(20, r.width / 2), r.y + r.height / 2]; })()"
        wv.evaluateJavaScript(js) { r, _ in
            guard let p = r as? [Double], p.count == 2 else { print("grouplinks-test: no element \(id)"); return }
            let loc = wv.convert(NSPoint(x: p[0], y: wv.isFlipped ? p[1] : wv.bounds.height - p[1]), to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let e = NSEvent.mouseEvent(with: type, location: loc, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                              pressure: type == .leftMouseDown ? 1 : 0) {
                    if type == .leftMouseDown { wv.mouseDown(with: e) } else { wv.mouseUp(with: e) }
                }
            }
        }
    }

    private func shoot(_ suffix: String, then: @escaping () -> Void) {
        let url = URL(fileURLWithPath: output.deletingPathExtension().path + suffix + ".png")
        SelfTest.writeWindowPNG(of: controller, to: url) { error in
            if let error { print("grouplinks-test: screenshot failed \(error)") } else { print("grouplinks-test: wrote \(url.path)") }
            then()
        }
    }

    private func finish() {
        print("grouplinks-test: \(failures == 0 ? "ALL PASS" : "\(failures) FAILED")")
        let code: Int32 = failures == 0 ? 0 : 1
        DispatchQueue.main.async { exit(code) }
    }
}
