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
        guard i < steps.count else { return finish() }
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
