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
        let b = controller.tabButtons[index] as? TabButton
        guard let menu = b?.menu(for: NSEvent()), let item = menu.items.first(where: { $0.title == title }), item.isEnabled,
              let action = item.action else { return check(false, "\(title) on tab \(index + 1) is in its menu and enabled") }
        NSApp.sendAction(action, to: item.target, from: item)
    }

    /// The tab strip's right-click menu: Duplicate, Close Tabs to the Right,
    /// Close Other Tabs (asks first past what ⌘⇧T can bring back).
    private func tabMenu() {
        let buttons = controller.tabButtons
        let menu = (buttons[1] as? TabButton)?.menu(for: NSEvent())
        check(titles(menu) == ["Reload Tab", "Duplicate Tab", "Mute Tab", "Pin Tab", "Add Tab to New Group", "Move Tab to New Window", "Move Tab to Window", "Close Tab", "Close Other Tabs", "Close Tabs to the Right"],
              "a tab's right-click menu: \(titles(menu))")
        let last = (buttons.last as? TabButton)?.menu(for: NSEvent())
        check(last?.items.first { $0.title == "Close Tabs to the Right" }?.isEnabled == false, "Close Tabs to the Right is greyed out on the last tab")
        // The loaded page (the URL tab), with a second page so it has a back list.
        guard let at = controller.tabs.firstIndex(where: { $0.url?.scheme == "http" }), let first = controller.tabs[at].url,
              let second = URL(string: first.absoluteString + "&page=2") else {
            check(false, "the tab menu checks need a URL tab (run with a url)"); return finish()
        }
        let source = controller.tabs[at]
        source.webView.load(URLRequest(url: second))
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [self] in reloadSleeping(source, at: at, url: first) }
    }

    /// Reload Tab on a sleeping tab shows it with its page loaded (waking it
    /// already loads it: the menu must not stop that load).
    private func reloadSleeping(_ source: Tab, at: Int, url: URL) {
        let sleeper = controller.makeTab(selecting: false, restoring: Tab.Closed(index: controller.tabs.count, url: url, title: "Sleeper", state: nil))
        controller.select(source)
        let i = controller.tabs.count - 1
        check(sleeper.isSuspended, "a sleeping tab to reload")
        choose("Reload Tab", on: i)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [self] in
            let wv = sleeper.liveWebView
            check(controller.current === sleeper && wv?.url == url && wv?.isLoading == false && wv?.title?.isEmpty == false,
                  "Reload Tab on a sleeping tab shows it loaded (title \(wv?.title ?? "nil"))")
            controller.close(sleeper, remember: false)
            controller.select(source)
            duplicate(source, at: at)
        }
    }

    private func duplicate(_ source: Tab, at: Int) {
        check(source.liveWebView?.canGoBack == true, "the page has a back list to copy")
        choose("Duplicate Tab", on: at)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [self] in
            let i = controller.tabs.firstIndex { $0 === controller.current } ?? -1
            let copy = controller.current
            check(controller.tabs.count == 5 && i == at + 1 && copy !== source, "Duplicate Tab opens a copy right after it, shown (tab \(i + 1)/\(controller.tabs.count))")
            check(copy?.displayTitle == source.displayTitle && copy?.url == source.url,
                  "the copy is the same page (\(copy?.displayTitle ?? "-") at \(copy?.url?.absoluteString ?? "-"))")
            check(copy?.liveWebView?.canGoBack == true, "with the same back list")
            // A form result on screen (even with a newer load pending) is copied without its history.
            source.committedWasPost = true
            source.lastNavigationWasPost = false
            controller.duplicate(source)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [self] in
                let postCopy = controller.current
                check(postCopy !== source && postCopy?.url == source.url && postCopy?.liveWebView?.canGoBack == false,
                      "a form result's copy keeps only its address, no history to re-send")
                source.committedWasPost = false
                // The tab in front (the first) is left of the closing ones: it stays in front.
                let front = controller.tabs[0]
                controller.select(front)
                choose("Close Tabs to the Right", on: at)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in
                    check(controller.tabs.count == at + 1 && controller.tabs.last === source && controller.current === front,
                          "Close Tabs to the Right closes the copies; the tab in front stays in front")
                    controller.select(source)
                    closeMany()
                }
            }
        }
    }

    private func closeMany() {
        // 22 sleeping tabs (no page loads): more than ⌘⇧T keeps.
        for n in 0..<22 {
            controller.makeTab(selecting: false, restoring: Tab.Closed(index: n + 1, url: URL(string: "http://127.0.0.1:9/t\(n)"), title: "T\(n)", state: nil))
        }
        let before = controller.tabs.count
        let firstTab = controller.tabs.first
        controller.closeOtherTabs(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [self] in
            let alert = controller.closeTabsAlert
            check(alert?.messageText == "Close \(before - 1) tabs?" && controller.tabs.count == before,
                  "closing \(before - 1) tabs asks first: \(alert?.messageText ?? "no alert")")
            check(alert?.buttons.last?.keyEquivalent == "\r", "Return is Cancel")
            let shot = URL(fileURLWithPath: output.deletingPathExtension().path + "-confirm.png")
            SelfTest.writeWindowPNG(of: controller, to: shot) { [self] _ in
                alert?.buttons.last?.performClick(nil)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in
                    check(controller.tabs.count == before && controller.closeTabsAlert == nil, "Cancel closes nothing")
                    controller.closeOtherTabs(nil)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [self] in
                        controller.closeTabsAlert?.buttons.first?.performClick(nil)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in
                            check(controller.tabs.count == 1, "Close Tabs closes them (\(controller.tabs.count) left)")
                            controller.reopenClosedTab(nil)
                            // Closed right to left: the first tab was closed last, so it comes back first, in its place.
                            let back = controller.current
                            check(controller.tabs.count == 2 && controller.tabs.first === back && back?.displayTitle == firstTab?.displayTitle,
                                  "⌘⇧T brings back the last one closed, the first tab, in its place (\(back?.displayTitle ?? "-"))")
                            if let t0 = controller.current { controller.close(t0, remember: false) }
                            menus()
                        }
                    }
                }
            }
        }
    }

    /// The standard items Safari has, with its keys; no key on two items.
    private func menus() {
        let all = Self.allItems(NSApp.mainMenu)
        func has(_ title: String, _ key: String, _ mods: NSEvent.ModifierFlags) {
            let found = all.filter { $0.title == title }
            check(found.count == 1 && found[0].keyEquivalent == key
                  && found[0].keyEquivalentModifierMask.intersection([.command, .option, .control, .shift]) == mods,
                  "menu has \(title) \(key.isEmpty ? "(no key)" : "key \(key.debugDescription)")")
        }
        has("Hide Others", "h", [.command, .option])
        has("Show All", "", [.command])
        has("Close Window", "W", [.command])
        has("Save As…", "s", [.command])
        has("Paste and Match Style", "V", [.command, .option, .shift])
        has("Stop", ".", [.command])
        has("Reload Page From Origin", "r", [.command, .option])
        has("Zoom", "", [.command])
        has("Bring All to Front", "", [.command])
        has("Merge All Windows", "", [.command])
        has("Search Tabs…", "A", [.command])
        // View ▸ Enter Full Screen: ours is ⌃⌘F, as in Safari. AppKit shows
        // it as fn-F (the globe key) and keeps ⌃⌘F on a hidden twin.
        let view = NSApp.mainMenu?.items.first { $0.submenu?.title == "View" }?.submenu
        let fs = Self.allItems(view).filter { $0.action == #selector(NSWindow.toggleFullScreen(_:)) }
        let mods: (NSMenuItem) -> NSEvent.ModifierFlags = { $0.keyEquivalentModifierMask.intersection([.command, .option, .control, .shift]) }
        check(fs.filter { !$0.isHidden }.count == 1 && fs.contains { $0.keyEquivalent == "f" && mods($0) == [.command, .control] },
              "View has one Enter Full Screen and ⌃⌘F reaches it (\(fs.map { "\($0.keyEquivalent) \($0.keyEquivalentModifierMask.rawValue) hidden=\($0.isHidden)" }))")
        // No shortcut on two items: (key with implied shift, modifiers).
        var seen: [String: NSMenuItem] = [:]
        var dupes: [String] = []
        // AppKit can add its own item twice (Start Dictation…): that twin, the
        // same AppKit action on the same key, isn't a clash. Any other pair is.
        let appKitOwn: Set<String> = ["startDictation:", "orderFrontCharacterPalette:"]
        let action: (NSMenuItem) -> String = { $0.action.map(NSStringFromSelector) ?? "" }
        for item in all where !item.keyEquivalent.isEmpty {
            let k = item.keyEquivalent
            var mods = item.keyEquivalentModifierMask.intersection([.command, .option, .control, .shift])
            if k != k.lowercased() || "{}".contains(k) { mods.insert(.shift) }
            let id = "\(k.lowercased())/\(mods.rawValue)"
            if let other = seen[id] {
                let twin = action(other) == action(item) && appKitOwn.contains(action(item))
                if !twin { dupes.append("\(other.title) = \(item.title)") }
            } else { seen[id] = item }
        }
        check(dupes.isEmpty, "no shortcut on two menu items \(dupes)")
        let stop = all.first { $0.action == #selector(BrowserWindowController.stopLoading(_:)) }
        check(stop.map { !controller.validateMenuItem($0) } == true, "Stop is greyed out with nothing loading")
        // A load that never answers: a loopback socket that listens and never replies.
        guard let port = Self.silentLoopbackPort() else { check(false, "silent loopback port"); return finish() }
        controller.current?.webView.load(URLRequest(url: URL(string: "http://127.0.0.1:\(port)/")!))
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [self] in
            let wv = controller.current?.liveWebView
            check(wv?.isLoading == true && stop.map { controller.validateMenuItem($0) } == true, "Stop is enabled while a page loads")
            if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime,
                                        windowNumber: controller.window?.windowNumber ?? 0, context: nil,
                                        characters: ".", charactersIgnoringModifiers: ".", isARepeat: false, keyCode: 47) {
                // The app's key monitor takes it before the page (which could swallow it).
                check(AppDelegate.handleTabKey(e, in: controller), "⌘. is taken before the page while it loads")
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [self] in
                check(wv?.isLoading == false, "⌘. stops it")
                // Nothing loading: ⌘. is left alone (Cancel in text fields and sheets).
                if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime,
                                            windowNumber: controller.window?.windowNumber ?? 0, context: nil,
                                            characters: ".", charactersIgnoringModifiers: ".", isARepeat: false, keyCode: 47) {
                    check(!AppDelegate.handleTabKey(e, in: controller), "with nothing loading, ⌘. is left to the focused field")
                }
                finish()
            }
        }
    }

    /// A listening socket on 127.0.0.1 that never accepts or answers (the
    /// kernel completes the connection; the request then waits). Kept open
    /// until the process exits.
    static func silentLoopbackPort() -> UInt16? {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        addr.sin_port = 0
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let ok = withUnsafeMutablePointer(to: &addr) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, len) == 0 && listen(fd, 8) == 0 && getsockname(fd, $0, &len) == 0 }
        }
        guard ok else { close(fd); return nil }
        return UInt16(bigEndian: addr.sin_port)
    }

    static func allItems(_ menu: NSMenu?) -> [NSMenuItem] {
        (menu?.items ?? []).flatMap { [$0] + allItems($0.submenu) }.filter { !$0.isSeparatorItem }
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
