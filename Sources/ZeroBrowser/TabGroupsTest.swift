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
/// column shows them too; Ungroup and Close Group. Writes -strip.png and
/// -vertical.png. Prints PASS/FAIL, exits 0 only if all pass.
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
                after(0.4) { [self] in ending(g1, g2) }
            }
        }
    }

    private func ending(_ g1: UUID, _ g2: UUID) {
        let count = controller.tabs.count
        let members = controller.tabs.filter { $0.groupID == g2 }.count
        controller.ungroup(g2)
        check(controller.tabs.count == count && controller.tabGroups[g2] == nil && chips.count == 1, "Ungroup: the tabs stay, in no group, the chip goes")
        let inG1 = controller.tabs.filter { $0.groupID == g1 }.count
        controller.closeGroup(g1)
        after(0.4) { [self] in
            check(members == 1 && controller.tabs.count == count - inG1 && controller.tabGroups.isEmpty && chips.isEmpty,
                  "Close Group closes its \(inG1) tabs; no group left (\(order))")
            finish()
        }
    }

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
