import AppKit

/// `ZeroBrowser --keytest out.png [url]`: opens 4 tabs (tab 2 loads `url` if
/// given), posts real key events through the app's event queue (so menu key
/// equivalents and the tab key monitor both run) and checks the selected tab
/// and the address bar after each one. Prints PASS/FAIL lines, writes a
/// screenshot and exits with the number of failures.
final class KeyTest {
    let controller: BrowserWindowController
    let output: URL
    let url: URL?
    private var failures = 0

    init(controller: BrowserWindowController, output: URL, url: URL?) {
        self.controller = controller; self.output = output; self.url = url
    }

    private struct Step {
        let name: String
        let chars: String
        let keyCode: UInt16
        let mods: NSEvent.ModifierFlags
        /// Expected (selected index, tab count) after the step.
        let expect: (Int, Int)
    }

    private let steps: [Step] = [
        Step(name: "cmd-1", chars: "1", keyCode: 18, mods: .command, expect: (0, 4)),
        Step(name: "ctrl-tab", chars: "\t", keyCode: 48, mods: .control, expect: (1, 4)),
        Step(name: "ctrl-shift-tab", chars: "\t", keyCode: 48, mods: [.control, .shift], expect: (0, 4)),
        Step(name: "cmd-9 (last)", chars: "9", keyCode: 25, mods: .command, expect: (3, 4)),
        Step(name: "cmd-shift-] (wraps)", chars: "}", keyCode: 30, mods: [.command, .shift], expect: (0, 4)),
        Step(name: "cmd-shift-[ (wraps)", chars: "{", keyCode: 33, mods: [.command, .shift], expect: (3, 4)),
        Step(name: "cmd-2", chars: "2", keyCode: 19, mods: .command, expect: (1, 4)),
        Step(name: "cmd-w", chars: "w", keyCode: 13, mods: .command, expect: (1, 3)),
        Step(name: "cmd-shift-t (reopen, same place)", chars: "T", keyCode: 17, mods: [.command, .shift], expect: (1, 4)),
        Step(name: "cmd-3 on AZERTY (types \")", chars: "\"", keyCode: 20, mods: .command, expect: (2, 4)),
        Step(name: "cmd-opt-w (close other tabs)", chars: "w", keyCode: 13, mods: [.command, .option], expect: (0, 1)),
        Step(name: "cmd-shift-t (first tab back first)", chars: "T", keyCode: 17, mods: [.command, .shift], expect: (0, 2)),
        Step(name: "cmd-shift-t (second tab, its place)", chars: "T", keyCode: 17, mods: [.command, .shift], expect: (1, 3)),
        Step(name: "cmd-shift-t (last tab, its place)", chars: "T", keyCode: 17, mods: [.command, .shift], expect: (3, 4)),
    ]

    func run() {
        controller.addTab(html: BenchPage.html(index: 1))
        if let url { controller.addTab(url: url) } else { controller.addTab(html: BenchPage.html(index: 2)) }
        controller.addTab(html: BenchPage.html(index: 3))
        controller.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.step(0) }
    }

    private func index() -> Int { controller.tabs.firstIndex { $0 === controller.current } ?? -1 }

    private func step(_ i: Int) {
        guard i < steps.count else { return tabMenu() }
        let s = steps[i]
        if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: s.mods, timestamp: ProcessInfo.processInfo.systemUptime,
                                    windowNumber: controller.window?.windowNumber ?? 0, context: nil,
                                    characters: s.chars, charactersIgnoringModifiers: s.chars, isARepeat: false, keyCode: s.keyCode) {
            if NSApp.keyWindow != nil {
                NSApp.postEvent(e, atStart: false) // the real path
            } else {
                // Headless sessions never get a key window, so posted keys are
                // dropped. Dispatch the same event through the same handlers:
                // the tab key monitor, else the menu item bound to that key.
                if i == 0 { print("keytest: no key window (headless); dispatching events directly") }
                if !AppDelegate.handleTabKey(e, in: controller), let item = Self.menuItem(for: e, in: NSApp.mainMenu),
                   let action = item.action {
                    NSApp.sendAction(action, to: controller, from: item)
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            let got = (self.index(), self.controller.tabs.count)
            let ok = got == s.expect
            if !ok { self.failures += 1 }
            let addr = self.controller.addressBarText
            print("keytest: \(ok ? "PASS" : "FAIL") \(s.name) -> tab \(got.0 + 1)/\(got.1) (expected \(s.expect.0 + 1)/\(s.expect.1)) title=\(self.controller.current?.displayTitle ?? "-") address=\(addr.isEmpty ? "(empty)" : addr)")
            self.step(i + 1)
        }
    }

    /// The enabled menu item whose key equivalent matches `event`.
    static func menuItem(for event: NSEvent, in menu: NSMenu?) -> NSMenuItem? {
        guard let menu else { return nil }
        let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])
        for item in menu.items {
            if let found = menuItem(for: event, in: item.submenu) { return found }
            guard !item.keyEquivalent.isEmpty else { continue }
            // Uppercase letters and shifted symbols in a key equivalent imply ⇧.
            let key = item.keyEquivalent
            let impliesShift = key != key.lowercased() || "{}".contains(key)
            var itemMods = item.keyEquivalentModifierMask.intersection([.command, .control, .option, .shift])
            if impliesShift { itemMods.insert(.shift) }
            if key == event.charactersIgnoringModifiers, itemMods == mods { return item }
        }
        return nil
    }

    private func check(_ ok: Bool, _ what: String) {
        if !ok { failures += 1 }
        print("keytest: \(ok ? "PASS" : "FAIL") \(what)")
    }

    private func titles(_ menu: NSMenu?) -> [String] { menu?.items.filter { !$0.isSeparatorItem }.map(\.title) ?? [] }

    private func choose(_ title: String, on index: Int) {
        let b = controller.tabButtonsForTest[index] as? TabButton
        guard let menu = b?.menu(for: NSEvent()), let item = menu.items.first(where: { $0.title == title }), item.isEnabled,
              let action = item.action else { return check(false, "\(title) on tab \(index + 1) is in its menu and enabled") }
        NSApp.sendAction(action, to: item.target, from: item)
    }

    /// The tab strip's right-click menu: Duplicate, Close Tabs to the Right,
    /// Close Other Tabs (asks first past what ⌘⇧T can bring back).
    private func tabMenu() {
        let buttons = controller.tabButtonsForTest
        let menu = (buttons[1] as? TabButton)?.menu(for: NSEvent())
        check(titles(menu) == ["Reload Tab", "Duplicate Tab", "Close Tab", "Close Other Tabs", "Close Tabs to the Right"],
              "a tab's right-click menu: \(titles(menu))")
        let last = (buttons.last as? TabButton)?.menu(for: NSEvent())
        check(last?.items.first { $0.title == "Close Tabs to the Right" }?.isEnabled == false, "Close Tabs to the Right is greyed out on the last tab")
        // The loaded page (the URL tab) if there is one.
        let at = controller.tabs.firstIndex { $0.url?.scheme == "http" } ?? 1
        let source = controller.tabs[at]
        let hadBack = source.liveWebView?.canGoBack ?? false
        choose("Duplicate Tab", on: at)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [self] in
            let i = controller.tabs.firstIndex { $0 === controller.current } ?? -1
            let copy = controller.current
            check(controller.tabs.count == 5 && i == at + 1 && copy !== source, "Duplicate Tab opens a copy right after it, shown (tab \(i + 1)/\(controller.tabs.count))")
            check(copy?.displayTitle == source.displayTitle && copy?.url == source.url,
                  "the copy is the same page (\(copy?.displayTitle ?? "-") at \(copy?.url?.absoluteString ?? "-"))")
            check((copy?.liveWebView?.canGoBack ?? false) == hadBack, "with the same back list (can go back: \(hadBack))")
            choose("Close Tabs to the Right", on: 0)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in
                check(controller.tabs.count == 1 && controller.current === controller.tabs.first, "Close Tabs to the Right of the first tab leaves it alone, shown")
                closeMany()
            }
        }
    }

    private func closeMany() {
        // 22 sleeping tabs (no page loads): more than ⌘⇧T keeps.
        for n in 0..<22 {
            controller.makeTab(selecting: false, restoring: Tab.Closed(index: n + 1, url: URL(string: "http://127.0.0.1:9/t\(n)"), title: "T\(n)", state: nil))
        }
        controller.closeOtherTabs(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [self] in
            let alert = controller.closeTabsAlert
            check(alert != nil && controller.tabs.count == 23, "closing 22 tabs asks first: \(alert?.messageText ?? "no alert")")
            check(alert?.buttons.last?.keyEquivalent == "\r", "Return is Cancel")
            let shot = URL(fileURLWithPath: output.deletingPathExtension().path + "-confirm.png")
            SelfTest.writeWindowPNG(of: controller, to: shot) { [self] _ in
                alert?.buttons.last?.performClick(nil)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in
                    check(controller.tabs.count == 23 && controller.closeTabsAlert == nil, "Cancel closes nothing")
                    controller.closeOtherTabs(nil)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [self] in
                        controller.closeTabsAlert?.buttons.first?.performClick(nil)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in
                            check(controller.tabs.count == 1, "Close Tabs closes them (\(controller.tabs.count) left)")
                            controller.reopenClosedTab(nil)
                            check(controller.tabs.count == 2 && controller.current?.displayTitle == "T0", "⌘⇧T brings back the nearest one first (\(controller.current?.displayTitle ?? "-"))")
                            if let t0 = controller.current { controller.close(t0, remember: false) }
                            finish()
                        }
                    }
                }
            }
        }
    }

    private func finish() {
        // The URL tab, if any, must show its address even though nobody typed.
        if let url, let tab = controller.tabs.first(where: { $0.url?.host == url.host }) {
            controller.select(tab)
            let ok = controller.addressBarText == tab.url?.absoluteString
            if !ok { failures += 1 }
            print("keytest: \(ok ? "PASS" : "FAIL") address bar shows page URL -> \(controller.addressBarText)")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            SelfTest.writeWindowPNG(of: self.controller, to: self.output) { error in
                print("keytest: shot \(error == nil ? self.output.path : "failed")")
                print("keytest: \(self.failures == 0 ? "ALL PASS" : "\(self.failures) FAILED")")
                exit(Int32(self.failures))
            }
        }
    }
}
