import AppKit
import BrowserCore

/// `ZeroBrowser --tabgroups-test out.png http://127.0.0.1:PORT/other.html`
/// (serve Tests/PinPages, any page works). Right-click a tab ▸ Add Tab to
/// New Group: a chip of a new color before it, a line of that color under
/// it, the name sheet (Save names it, Cancel leaves it unnamed); Add Tab to
/// Group ▸ moves a tab to the end of that group; a drag into a group's
/// middle joins it, a drag through one doesn't keep it; Remove from Group
/// takes a middle tab past the group's end; pinning leaves the group;
/// names are cleaned; the session keeps groups, names and colors; the
/// column shows them too; collapsing from the chip (hidden tabs, ⌃Tab,
/// Move Tab, drops and a close skip them, saved); Ungroup and Close
/// Group; ⇧⌘T brings a closed group back whole, a closed tab back into
/// its group, and a reopened window has its groups. Writes -strip.png, -vertical.png and -collapsed.png. Prints PASS/FAIL, exits 0 only if all pass.
final class TabGroupsTest {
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
        print("tabgroups-test: \(ok ? "PASS" : "FAIL") \(name)")
        if !ok { failures += 1 }
    }

    private func url(_ n: Int) -> URL {
        var c = URLComponents(url: page, resolvingAgainstBaseURL: false)!
        c.queryItems = [URLQueryItem(name: "n", value: String(n))]
        return c.url!
    }

    private func n(_ t: Tab) -> Int {
        let q = t.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "n" }?.value }
        return q.flatMap(Int.init) ?? -1
    }

    private var order: [Int] { controller.tabs.map(n) }
    private func tab(_ number: Int) -> Tab? { controller.tabs.first { n($0) == number } }
    private func button(_ t: Tab) -> TabButton? { controller.tabButtons.compactMap { $0 as? TabButton }.first { $0.tab === t } }
    private var chips: [TabGroupChip] { controller.tabStripView.subviews.compactMap { $0 as? TabGroupChip } }
    /// The strip's views in order: "c" for a chip, the tab's number for a tab.
    private var layout: [String] {
        (controller.tabStripView as? NSStackView)?.arrangedSubviews.map { v -> String in
            if v is TabGroupChip { return "c" }
            return (v as? TabButton)?.tab.map { String(n($0)) } ?? "?"
        } ?? []
    }
    private func groupOf(_ number: Int) -> UUID? { tab(number)?.groupID }
    private func item(_ m: NSMenu, _ title: String) -> NSMenuItem? { m.items.first { $0.title == title } }

    func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in
            print("tabgroups-test: FAIL timed out"); self?.failures += 1; self?.finish()
        }
        controller.open(url(0), typed: true)
        for i in 1..<8 {
            controller.makeTab(selecting: false, restoring: Tab.Closed(index: i, url: url(i), title: "Page \(i)", state: nil))
        }
        after(1.5) { [self] in grouping() }
    }

    private func grouping() {
        guard let t0 = tab(0), let t2 = tab(2), let t5 = tab(5) else { check(false, "eight tabs"); return finish() }
        controller.setPinned(t0, true)
        // The tab menu has the group items; a pinned tab can't be grouped.
        let m2 = controller.tabMenu(for: t2)
        check(item(m2, "Add Tab to New Group")?.isEnabled == true && item(m2, "Remove from Group") == nil && item(m2, "Add Tab to Group") == nil,
              "a tab's menu: Add Tab to New Group (nothing to add to or remove from yet)")
        check(item(controller.tabMenu(for: t0), "Add Tab to New Group")?.isEnabled == false, "a pinned tab can't be grouped")
        // Add Tab to New Group, from its menu: the name sheet comes up; Cancel leaves it unnamed.
        if let it = item(m2, "Add Tab to New Group"), let a = it.action { NSApp.sendAction(a, to: it.target, from: it) }
        guard let g1 = groupOf(2), let alert = controller.askingGroupNameForTest else {
            check(false, "Add Tab to New Group makes a group and asks its name"); return finish()
        }
        check(controller.window?.attachedSheet === alert.window, "Add Tab to New Group asks for the group's name in a sheet")
        controller.window?.endSheet(alert.window, returnCode: .alertSecondButtonReturn)
        after(0.3) { [self] in
            check(controller.tabGroups[g1]?.name == "" && chips.count == 1 && chips[0].isDot, "Cancel: the group stays, unnamed, shown as a dot of its color")
            check(layout == ["0", "1", "c", "2", "3", "4", "5", "6", "7"], "the chip sits just before the group's tab (\(layout))")
            let tags = controller.tabButtons.map(\.tag)
            check(controller.tabButtons.count == controller.tabs.count && tags == Array(controller.tabs.indices),
                  "with a chip in the strip, each tab button still carries its tab's index (\(tags))")
            check(button(t2)?.groupColor != nil && button(tab(3)!)?.groupColor == nil, "the grouped tab has its group's line, the next one none")
            // A second group from the menu, named in the sheet.
            let m5 = controller.tabMenu(for: t5)
            if let it = item(m5, "Add Tab to New Group"), let a = it.action { NSApp.sendAction(a, to: it.target, from: it) }
            guard let g2 = groupOf(5), let alert2 = controller.askingGroupNameForTest, let field = alert2.accessoryView as? NSTextField else {
                check(false, "a second group with its name sheet"); return finish()
            }
            check(controller.tabGroups[g2]?.color != controller.tabGroups[g1]?.color, "a new group gets a color no group uses yet")
            field.stringValue = "Read later"
            controller.window?.endSheet(alert2.window, returnCode: .alertFirstButtonReturn)
            after(0.3) { [self] in moving(g1, g2) }
        }
    }

    private func moving(_ g1: UUID, _ g2: UUID) {
        guard let t1 = tab(1), let t3 = tab(3), let t4 = tab(4), let t2 = tab(2) else { return finish() }
        check(controller.tabGroups[g2]?.name == "Read later" && chips.contains { $0.name == "Read later" }, "Save names the group; its chip shows the name")
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        let cw = chips.first { $0.name == "Read later" }?.frame.width ?? 0
        check(cw > 40 && cw < 100, "the chip is as wide as its name, not stretched across the strip (\(cw) pt)")
        // A one-tab group's tab moved (keyboard), then dragged two places and back: the group goes with it.
        if let t5 = tab(5), let i = controller.tabs.firstIndex(where: { $0 === t5 }) {
            controller.moveTab(at: i, to: i + 1)
            check(groupOf(5) == g2 && controller.tabGroups[g2]?.name == "Read later", "moving a group's only tab keeps the group (\(order))")
            controller.draggedTabStartGroup = (t5, g2)
            for d in [1, 1, -1, -1] { if let j = controller.tabs.firstIndex(where: { $0 === t5 }) { controller.moveTab(at: j, to: j + d) } }
            controller.draggedTabStartGroup = nil
            controller.moveTab(at: controller.tabs.firstIndex { $0 === t5 }!, to: 5)
            check(groupOf(5) == g2 && order == [0, 1, 2, 3, 4, 5, 6, 7], "dragged about, it still has its group, back in place (\(order))")
        }
        // Add Tab to Group ▸: the tab goes to the end of that group.
        let m4 = controller.tabMenu(for: t4)
        let sub = item(m4, "Add Tab to Group")?.submenu
        check(Set(sub?.items.map(\.title) ?? []) == ["Grey group", "Read later"],
              "Add Tab to Group lists the window's groups (\(sub?.items.map(\.title) ?? []))")
        controller.addTab(t4, toGroup: g1)
        check(order == [0, 1, 2, 4, 3, 5, 6, 7] && groupOf(4) == g1, "Add Tab to Group moves the tab to the group's end (\(order))")
        // An ungrouped tab dropped between two of the group's tabs joins it.
        if let i = controller.tabs.firstIndex(where: { $0 === t3 }) { controller.moveTab(at: i, to: 3) }
        check(order == [0, 1, 2, 3, 4, 5, 6, 7] && groupOf(3) == g1, "a tab moved into the middle of a group joins it (\(order))")
        // Dragged through a group and out the other side: in no group.
        controller.draggedTabStartGroup = (t1, nil)
        // Through the group (indices 2-4 once it moves) to just past its end.
        for to in [2, 3, 4] {
            if let i = controller.tabs.firstIndex(where: { $0 === t1 }) { controller.moveTab(at: i, to: to) }
        }
        controller.draggedTabStartGroup = nil
        check(order == [0, 2, 3, 4, 1, 5, 6, 7] && groupOf(1) == nil && [2, 3, 4].allSatisfy { groupOf($0) == g1 },
              "a tab dragged through a group comes out in no group; the group stays whole (\(order))")
        // A group's tab dragged out next to it stays; one tab further, it leaves.
        controller.draggedTabStartGroup = (t4, g1)
        if let i = controller.tabs.firstIndex(where: { $0 === t4 }) { controller.moveTab(at: i, to: i + 1) }
        let afterOne = groupOf(4)
        controller.draggedTabStartGroup = nil
        check(afterOne == nil, "the group's last tab dragged past a tab outside leaves the group")
        controller.addTab(t4, toGroup: g1)
        // Remove from Group on the middle tab: it goes past the group's end.
        check(item(controller.tabMenu(for: t3), "Remove from Group") != nil, "a grouped tab's menu has Remove from Group")
        controller.removeFromGroup(t3)
        let run = controller.tabs.indices.filter { controller.tabs[$0].groupID == g1 }
        check(groupOf(3) == nil && run == Array(run.first!...run.last!) && controller.tabs.firstIndex { $0 === t3 } == run.last! + 1,
              "Remove from Group takes a middle tab just past the group's end (\(order))")
        // Pinning a grouped tab takes it out.
        controller.setPinned(t2, true)
        check(groupOf(2) == nil && t2.isPinned, "a pinned tab leaves its group")
        controller.setPinned(t2, false)
        // Names are cleaned, colors change.
        controller.renameGroup(g1, to: "Work\u{202E}\n  stuff")
        check(controller.tabGroups[g1]?.name == "Work stuff", "a group's name is cleaned (no bidi override, no line break): \(controller.tabGroups[g1]?.name ?? "nil")")
        controller.setGroupColor(g1, .green)
        check(controller.tabGroups[g1]?.color == .green && button(t4)?.groupColor == .systemGreen, "a new color reaches the tabs' lines")
        // VoiceOver.
        let chip = chips.first { $0.name == "Work stuff" }
        check(chip?.accessibilityRole() == .button && chip?.accessibilityLabel()?.hasPrefix("Tab group: Work stuff, ") == true,
              "VoiceOver hears the chip as a button with the group and its tab count (\(chip?.accessibilityLabel() ?? "nil"))")
        check(button(t4)?.accessibilityLabel()?.hasSuffix(", in group Work stuff") == true, "and a tab's group (\(button(t4)?.accessibilityLabel() ?? "nil"))")
        check(controller.groupMenu(for: g1).items.map(\.title).contains("Close Group"), "the chip's menu has Rename, colors, Ungroup and Close Group")
        session(g1, g2)
    }

    private func session(_ g1: UUID, _ g2: UUID) {
        let w = controller.sessionWindow()
        check(w.groups?.count == 2 && w.groups?.first?.name == "Work stuff" && w.groups?.first?.color == .green,
              "the session keeps both groups, their names and colors (\(w.groups ?? []))")
        // Back from the file: the same groups, the same tabs in them.
        guard let data = try? SessionSnapshot(windows: [w]).encoded(), let back = SessionSnapshot.decode(data)?.windows.first else {
            check(false, "the session round-trips"); return finish()
        }
        let restored = BrowserWindowController(initialURL: nil, restoring: back)
        let names = restored.tabs.map { t in t.groupID.flatMap { restored.tabGroups[$0]?.name } ?? "-" }
        let here = controller.tabs.map { t in t.groupID.flatMap { controller.tabGroups[$0]?.name } ?? "-" }
        check(names == here && restored.tabGroups.count == 2, "a restored window has the same groups on the same tabs (\(names))")
        restored.tabs.forEach { restored.close($0, remember: false) }
        restored.window?.close()
        after(0.3) { [self] in
            shoot("-strip") { [self] in vertical(g1, g2) }
        }
    }

    private func vertical(_ g1: UUID, _ g2: UUID) {
        VerticalTabsSetting.isOn = true
        after(0.6) { [self] in
            check(chips.count == 2 && controller.tabButtons.compactMap { $0 as? TabButton }.filter { $0.groupColor != nil }.allSatisfy(\.groupMarkVertical),
                  "in the column: the chips, and a bar at each grouped row's left")
            shoot("-vertical") { [self] in
                VerticalTabsSetting.isOn = false
                after(0.4) { [self] in collapsing(g1, g2) }
            }
        }
    }

    private func members(of id: UUID) -> [Tab] { controller.tabs.filter { $0.groupID == id } }
    private func isHidden(_ t: Tab) -> Bool { button(t)?.isHidden ?? false }

    /// Collapse from the chip (a click, as in Chrome and Firefox): its
    /// tabs leave the strip but the one in front; ⌃Tab, Move Tab and a
    /// close skip them; a drop never lands inside; the session keeps it.
    private func collapsing(_ g1: UUID, _ g2: UUID) {
        guard let t0 = tab(0), let chip = chips.first(where: { $0.id == g1 }) else {
            check(false, "the Work stuff chip before collapsing"); return finish()
        }
        controller.select(t0)
        // Three tabs in it (earlier steps took some out), so hiding "the others" means something.
        for t in [tab(2), tab(3)].compactMap({ $0 }) where t.groupID != g1 { controller.addTab(t, toGroup: g1) }
        // An unpinned, ungrouped tab just before the group (for ⌃Tab and Move Tab Right).
        if let t1 = tab(1), let i = controller.tabs.firstIndex(where: { $0 === t1 }), let f = controller.tabs.firstIndex(where: { $0.groupID == g1 }), i > f {
            controller.placeTabForGroup(from: i, to: f)
            controller.renderTabs()
        }
        let members = members(of: g1)
        check(members.count >= 3, "three tabs in the group to collapse (\(members.count))")
        check(controller.groupMenu(for: g1).items.first?.title == "Collapse Group", "the chip's menu starts with Collapse Group")
        check(chip.isAccessibilityExpanded(), "VoiceOver hears an expanded group")
        _ = chip.accessibilityPerformPress() // what a click does
        check(controller.tabGroups[g1]?.collapsed == true && members.allSatisfy(isHidden),
              "a click on the chip collapses the group: its \(members.count) tabs leave the strip")
        guard let c = chips.first(where: { $0.id == g1 }), let win = controller.window,
              let first = controller.tabs.firstIndex(where: { $0.groupID == g1 }),
              let last = controller.tabs.lastIndex(where: { $0.groupID == g1 }) else {
            check(false, "the collapsed group's chip and place"); return finish()
        }
        check(c.name == "Work stuff · \(members.count)", "the collapsed chip says how many tabs it holds (\(c.name))")
        check(c.accessibilityLabel()?.hasSuffix(", collapsed") == true && !c.isAccessibilityExpanded(),
              "VoiceOver hears it collapsed (\(c.accessibilityLabel() ?? "nil"))")
        check(controller.groupMenu(for: g1).items.first?.title == "Expand Group", "and its menu offers Expand Group")
        check(controller.tabButtons.count == controller.tabs.count, "hidden tabs keep their buttons (one per tab)")
        // Drops: past the chip's middle is past the whole group, never inside it.
        win.contentView?.layoutSubtreeIfNeeded()
        let frames = controller.tabFramesInWindow()
        let cr = c.convert(c.bounds, to: nil)
        check(frames.count == controller.tabs.count
              && (first...last).allSatisfy { abs(frames[$0].minX - Double(cr.minX)) < 0.5 && abs(frames[$0].maxX - Double(cr.maxX)) < 0.5 },
              "each hidden tab measures as its chip, for the drag math")
        let left = controller.insertionIndex(for: members[0], atScreen: win.convertPoint(toScreen: NSPoint(x: cr.minX + 2, y: cr.midY)))
        let right = controller.insertionIndex(for: members[0], atScreen: win.convertPoint(toScreen: NSPoint(x: cr.maxX - 2, y: cr.midY)))
        check(left == first && right == last + 1,
              "a tab dropped on the chip lands before or after the group, never in it (\(left), \(right); group \(first)-\(last))")
        // ⌃Tab from the tab before the group goes over it.
        guard first > 0 else { check(false, "a tab before the group"); return finish() }
        let before = controller.tabs[first - 1]
        controller.select(before)
        let afterGroup = controller.tabs.indices.contains(last + 1) ? controller.tabs[last + 1] : controller.tabs.first { !$0.isPinned }
        controller.selectTab(offset: 1)
        check(controller.current === afterGroup && members.allSatisfy(isHidden), "⌃Tab skips a collapsed group's tabs (to the tab just past it)")
        // Move Tab Right over it: the tab lands past the group, in no group.
        if before.isPinned {
            check(false, "an unpinned tab before the group (\(order))")
        } else {
            controller.select(before)
            controller.moveCurrentTab(by: 1)
            let i = controller.tabs.firstIndex { $0 === before } ?? -1
            let run = controller.tabs.indices.filter { controller.tabs[$0].groupID == g1 }
            check(before.groupID == nil && i == (run.last ?? -2) + 1 && run.count == members.count && run.last! - run.first! == run.count - 1,
                  "Move Tab Right passes the whole collapsed group (\(order))")
        }
        // A tab of the group brought to the front (Search Tabs, ⌘1…⌘9) shows alone; the group stays collapsed.
        let m = members[members.count / 2]
        controller.select(m)
        check(!isHidden(m) && members.filter { $0 !== m }.allSatisfy(isHidden) && controller.tabGroups[g1]?.collapsed == true,
              "a collapsed group's tab in front is shown, the others stay hidden")
        // With its middle tab in front, the measures stay in order along the strip (a press doesn't move it)…
        win.contentView?.layoutSubtreeIfNeeded()
        let fr = controller.tabFramesInWindow()
        check(zip(fr, fr.dropFirst()).allSatisfy { $0.minX <= $1.minX + 0.5 }, "the strip's measures stay in order with a middle tab in front")
        if let mi = controller.tabs.firstIndex(where: { $0 === m }) {
            check(TabReorder.dropIndex(dragging: mi, pointerX: (fr[mi].minX + fr[mi].maxX) / 2 + 3, frames: fr, pinned: controller.tabs.map(\.isPinned)) == mi,
                  "a press on that tab, moved a few points, doesn't reorder it")
            // …and a drop between the chip and that tab (from another window) goes outside the group.
            if let mb = button(m) {
                let r = mb.convert(mb.bounds, to: nil)
                let gi = controller.tabs.indices.filter { controller.tabs[$0].groupID == g1 }
                for x in [r.minX + 3, r.maxX - 3] {
                    let at = controller.insertionIndex(for: members[0], atScreen: win.convertPoint(toScreen: NSPoint(x: x, y: r.midY)))
                    check(at == gi.first! || at == gi.last! + 1, "a drop next to the group's tab in front lands outside the group (\(at); group \(gi.first!)-\(gi.last!))")
                }
            }
        }
        shoot("-collapsed") { [self] in collapsedClose(g1, g2, members) }
    }

    private func collapsedClose(_ g1: UUID, _ g2: UUID, _ members: [Tab]) {
        guard let t0 = tab(0), let lastMember = members.last, let li = controller.tabs.firstIndex(where: { $0 === lastMember }) else {
            check(false, "the collapsed group's tabs before the close steps"); return finish()
        }
        controller.select(t0)
        check(members.allSatisfy(isHidden), "another tab in front: it hides again")
        // The group at the very end, a new tab after it: closing that tab doesn't open the group.
        let gi = controller.tabs.firstIndex { $0.groupID == g1 } ?? li
        for _ in 0..<members.count { controller.placeTabForGroup(from: gi, to: controller.tabs.count - 1) }
        controller.renderTabs()
        let extra = controller.makeTab(selecting: true, restoring: Tab.Closed(index: controller.tabs.count, url: url(50), title: "Extra", state: nil))
        check(extra.groupID == nil && members.allSatisfy { $0.groupID == g1 }, "a new tab after a collapsed group isn't in it (\(order))")
        controller.close(extra, remember: false)
        check(controller.current?.groupID != g1 && members.allSatisfy(isHidden),
              "closing the tab after a collapsed group picks a shown tab (\(controller.current.map(n) ?? -1))")
        // The session keeps it collapsed.
        let w = controller.sessionWindow()
        let back = (try? SessionSnapshot(windows: [w]).encoded()).flatMap(SessionSnapshot.decode)?.windows.first
        check(w.groups?.first { $0.name == "Work stuff" }?.collapsed == true && back?.groups?.first { $0.name == "Work stuff" }?.collapsed == true,
              "the session keeps the group collapsed")
        if let back {
            let rw = BrowserWindowController(initialURL: nil, restoring: back)
            let hiddenCount = rw.tabButtons.filter(\.isHidden).count
            check(hiddenCount == members.count, "a restored window shows it collapsed (\(hiddenCount) of \(members.count) hidden)")
            rw.tabs.forEach { rw.close($0, remember: false) }
            rw.window?.close()
        }
        // Expand Group from the chip's menu.
        if let it = controller.groupMenu(for: g1).items.first, let a = it.action { NSApp.sendAction(a, to: it.target, from: it) }
        check(controller.tabGroups[g1]?.collapsed == false && !members.contains(where: isHidden), "Expand Group brings its tabs back")
        // A link opened in the background from the group's tab in front lands in the group, which opens to show it.
        controller.setGroupCollapsed(g1, true)
        let front = members[0]
        controller.select(front)
        if let fi = controller.tabs.firstIndex(where: { $0 === front }) {
            let link = controller.makeTab(selecting: false, at: fi + 1, restoring: Tab.Closed(index: fi + 1, url: url(51), title: "Link", state: nil))
            controller.renderTabs()
            check(link.groupID == g1 && controller.tabGroups[g1]?.collapsed == false && !isHidden(link),
                  "a background tab opened inside a collapsed group opens the group, so it's seen")
            controller.close(link, remember: false)
        }
        // Add Tab to Group ▸ a collapsed group opens it too (as in Chrome).
        controller.setGroupCollapsed(g1, true)
        if let t6 = tab(6), t6.groupID == nil {
            controller.addTab(t6, toGroup: g1)
            check(t6.groupID == g1 && controller.tabGroups[g1]?.collapsed == false && !isHidden(t6), "Add Tab to Group opens a collapsed group")
            controller.removeFromGroup(t6)
        } else { check(false, "tab 6 outside the groups") }
        after(0.3) { [self] in ending(g1, g2) }
    }

    private func ending(_ g1: UUID, _ g2: UUID) {
        let count = controller.tabs.count
        let members = controller.tabs.filter { $0.groupID == g2 }.count
        controller.ungroup(g2)
        check(controller.tabs.count == count && controller.tabGroups[g2] == nil && chips.count == 1, "Ungroup: the tabs stay, in no group, the chip goes")
        let inG1 = controller.tabs.filter { $0.groupID == g1 }.count
        let before = order, info = controller.tabGroups[g1]
        let pattern = controller.tabs.map { $0.groupID == g1 }
        controller.closeGroup(g1)
        after(0.4) { [self] in
            check(members == 1 && controller.tabs.count == count - inG1 && controller.tabGroups.isEmpty && chips.isEmpty,
                  "Close Group closes its \(inG1) tabs; no group left (\(order))")
            reopening(g1, before: before, pattern: pattern, info: info)
        }
    }

    /// ⇧⌘T after Close Group, a single grouped tab closed and reopened,
    /// and a closed window's groups.
    private func reopening(_ g1: UUID, before: [Int], pattern: [Bool], info: SessionSnapshot.GroupEntry?) {
        controller.reopenClosedTab(nil)
        after(0.4) { [self] in
            let back = controller.tabGroups[g1]
            check(order == before && controller.tabs.map { $0.groupID == g1 } == pattern,
                  "one ⇧⌘T brings the closed group back whole, each tab in its place (\(order), was \(before))")
            check(back?.name == info?.name && back?.color == info?.color && back?.collapsed == false && chips.count == 1,
                  "the group comes back with its name and color, open (\(back?.name ?? "nil"))")
            shoot("-reopened") { [self] in reopenOne(g1, before: before, pattern: pattern, info: info) }
        }
    }

    private func reopenOne(_ g1: UUID, before: [Int], pattern: [Bool], info: SessionSnapshot.GroupEntry?) {
        do {
            let members = controller.tabs.filter { $0.groupID == g1 }
            guard members.count >= 2 else { check(false, "a group of two or more to reopen from"); return finish() }
            let m = members[1], number = n(m)
            controller.close(m)
            check(controller.tabs.filter { $0.groupID == g1 }.count == members.count - 1, "a grouped tab closes")
            controller.reopenClosedTab(nil)
            after(0.4) { [self] in
                check(order == before && groupOf(number) == g1, "⇧⌘T puts a closed tab back in its group, in its place (\(order))")
                controller.setGroupCollapsed(g1, true)
                guard let snap = controller.closedWindowSnapshot() else { check(false, "a closed window's snapshot"); return finish() }
                let wc = BrowserWindowController(initialURL: nil, reopening: snap)
                let ids = Set(wc.tabs.compactMap(\.groupID))
                let reopenedPattern = wc.tabs.map { $0.groupID != nil }
                check(ids.count == 1 && reopenedPattern == pattern && wc.tabGroups.first?.value.name == info?.name
                      && wc.tabGroups.first?.value.collapsed == true,
                      "Reopen Closed Window brings back its groups on the same tabs, collapsed as they were (\(reopenedPattern))")
                reopenedWindow = wc
                onlyAGroup()
            }
        }
    }
    /// Close Group on a window holding only that group closes the window:
    /// it reopens with the whole group, in order, the tab in front in front.
    private func onlyAGroup() {
        let w = BrowserWindowController(initialURL: url(10))
        w.makeTab(selecting: false, restoring: Tab.Closed(index: 1, url: url(11), title: "Page 11", state: nil))
        w.makeTab(selecting: false, restoring: Tab.Closed(index: 2, url: url(12), title: "Page 12", state: nil))
        groupWindow = w
        after(1.0) { [self] in
            guard let g = w.addToNewGroup(w.tabs[0]) else { check(false, "a window of one group"); return finish() }
            w.tabs.dropFirst().forEach { w.addTab($0, toGroup: g) }
            w.renameGroup(g, to: "Only")
            w.select(w.tabs[1])
            let was = w.tabs.map(n)
            w.closeGroup(g)
            after(0.4) { [self] in
                guard let snap = w.closedWindowSnapshot() else { check(false, "the closed window can come back"); return finish() }
                let back = BrowserWindowController(initialURL: nil, reopening: snap)
                let ids = Set(back.tabs.compactMap(\.groupID))
                check(back.tabs.map(n) == was && ids.count == 1 && back.tabs.allSatisfy { $0.groupID != nil }
                      && back.tabGroups.first?.value.name == "Only" && back.current.map(n) == 11,
                      "Close Group closed its window: it reopens with the whole group in order, the front tab in front (\(back.tabs.map(n)), was \(was))")
                groupWindow = back
                searching()
            }
        }
    }
    /// Search Tabs finds a collapsed group's hidden tabs by the group's
    /// name, each row says its group, and picking one shows it.
    private func searching() {
        guard let g = controller.tabs.first(where: { $0.groupID != nil })?.groupID, let info = controller.tabGroups[g] else {
            check(false, "a group to search for"); return finish()
        }
        controller.setGroupCollapsed(g, true)
        if let outside = controller.tabs.first(where: { $0.groupID == nil && !$0.isPinned }) { controller.select(outside) }
        let members = controller.tabs.filter { $0.groupID == g }
        controller.searchTabs(nil)
        guard let s = controller.tabSearch, s.isShown else { check(false, "Search Tabs opens"); return finish() }
        s.field.stringValue = info.name.lowercased()
        s.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: s.field))
        let rows = s.rowsForTest
        let opens = rows.indices.filter { rows[$0].hasPrefix("open:") }
        let hidden = hiddenMembers(members)
        check(opens.count == members.count && hidden > 0,
              "the group's name finds all its \(members.count) tabs, \(hidden) of them hidden by the collapsed group (\(rows))")
        let label = opens.first.flatMap { s.rowLabelForTest($0) } ?? ""
        check(label.contains("Group \(info.name), collapsed"), "a row says its group, and that it is collapsed (\(label))")
        shootSearch { [self] in
            guard let i = opens.first else { check(false, "a row to pick"); return finish() }
            s.pick(i)
            after(0.3) { [self] in
                let shown = controller.current.flatMap { button($0) }.map { !$0.isHidden } ?? false
                check(controller.current?.groupID == g && shown, "picking a tab of the collapsed group brings it to the front, shown")
                moving()
            }
        }
    }

    private func hiddenMembers(_ members: [Tab]) -> Int { members.filter { button($0)?.isHidden == true }.count }

    private func shootSearch(then: @escaping () -> Void) {
        after(0.3) { [self] in shoot("-search", then: then) }
    }

    /// Move Group to New Window (live tabs, in order, name, color and
    /// collapsed state), greyed out for a group that is all its window
    /// has; then Merge All Windows brings it back as a group.
    private func moving() {
        guard let g = controller.tabs.first(where: { $0.groupID != nil })?.groupID, let info = controller.tabGroups[g] else {
            check(false, "a group to move"); return finish()
        }
        let members = controller.tabs.filter { $0.groupID == g }
        guard members.count >= 2 else { check(false, "a group of two to move"); return finish() }
        controller.select(members[1])
        let count = controller.tabs.count, moved = members.map(n)
        let pages = members.map { $0.liveWebView.map(ObjectIdentifier.init) }
        let menuItem = item(controller.groupMenu(for: g), "Move Group to New Window")
        check(menuItem?.isEnabled == true, "the chip's menu has Move Group to New Window")
        guard let wc = controller.moveGroupToNewWindow(g) else { check(false, "Move Group to New Window opens a window"); return finish() }
        let ids = Set(wc.tabs.compactMap(\.groupID))
        let there = ids.first.flatMap { wc.tabGroups[$0] }
        check(wc.tabs.map(n) == moved && ids.count == 1 && wc.tabs.allSatisfy { $0.groupID != nil }
              && there?.name == info.name && there?.color == info.color && there?.collapsed == info.collapsed,
              "the group's tabs move in order, with its name, color and collapsed state (\(wc.tabs.map(n)))")
        check(pages[1] != nil && wc.tabs.map { $0.liveWebView.map(ObjectIdentifier.init) } == pages,
              "their pages keep running (the same web views, the front one live)")
        check(controller.tabs.count == count - members.count && controller.tabGroups[g] == nil
              && controller.current.map { t in !members.contains { $0 === t } } == true && wc.current === members[1],
              "the group left this window; a tab outside it is in front here, its front tab there (\(order))")
        check(ids.first.map { wc.groupMenu(for: $0) }.flatMap { item($0, "Move Group to New Window") }?.isEnabled == false,
              "greyed out when the group is all its window has")
        let wcOrder = wc.tabs.map(n), before = order
        after(0.5) { [self] in
            SelfTest.writeWindowPNG(of: wc, to: URL(fileURLWithPath: output.deletingPathExtension().path + "-moved.png")) { [self] _ in
                controller.mergeAllWindows(nil)
                after(0.5) { [self] in
                    let merged = controller.tabs.filter { t in moved.contains(n(t)) }
                    let mids = Set(merged.compactMap(\.groupID))
                    check(order == before + wcOrder && mids.count == 1 && merged.allSatisfy { $0.groupID != nil }
                          && mids.first.flatMap { controller.tabGroups[$0] }?.name == info.name,
                          "Merge All Windows brings the group back whole, in order, still a group (\(order))")
                    finish()
                }
            }
        }
    }

    /// Kept until exit (these windows are never shown).
    private var reopenedWindow: BrowserWindowController?
    private var groupWindow: BrowserWindowController?

    private func shoot(_ suffix: String, then: @escaping () -> Void) {
        let url = URL(fileURLWithPath: output.deletingPathExtension().path + suffix + ".png")
        SelfTest.writeWindowPNG(of: controller, to: url) { error in
            if let error { print("tabgroups-test: screenshot failed \(error)") } else { print("tabgroups-test: wrote \(url.path)") }
            then()
        }
    }

    private func finish() {
        print("tabgroups-test: \(failures == 0 ? "ALL PASS" : "\(failures) FAILED")")
        let code: Int32 = failures == 0 ? 0 : 1
        DispatchQueue.main.async { exit(code) }
    }

    private func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }
}
