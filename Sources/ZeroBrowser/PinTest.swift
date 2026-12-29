import AppKit
import BrowserCore
import WebKit

/// `ZeroBrowser --pin-test out.png http://127.0.0.1:PORT/other.html`
/// (serve Tests/AudioPages, any page works). Pins tabs from the tab menu and
/// checks: pinned tabs move to a compact block at the left; new tabs and
/// popups never land inside it; Close Other Tabs and Close Tabs to the Right
/// keep pinned tabs; ⌘⇧T brings a pinned tab back pinned in its place; the
/// session keeps the pin and restores pinned tabs first; Unpin moves the
/// tab back. Prints PASS/FAIL per check, exits 0 only if all pass.
final class PinTest {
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
        print("pin-test: \(ok ? "PASS" : "FAIL") \(name)")
        if !ok { failures += 1 }
    }

    private func url(_ n: Int) -> URL {
        var c = URLComponents(url: page, resolvingAgainstBaseURL: false)!
        c.queryItems = [URLQueryItem(name: "n", value: String(n))]
        return c.url!
    }

    /// Tab number from its URL (?n=…), -1 for any other page.
    private func n(_ t: Tab) -> Int {
        let q = t.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "n" }?.value }
        return q.flatMap(Int.init) ?? -1
    }

    private static let names = ["Zero", "Alpha", "Bravo", "Charlie", "Delta", "Echo", "Foxtrot", "Golf", "Hotel"]
    private func closed(_ i: Int) -> Tab.Closed { Tab.Closed(index: i, url: url(i), title: Self.names[i], state: nil) }

    private var order: [Int] { controller.tabs.map(n) }
    private var pins: [Bool] { controller.tabs.map(\.isPinned) }

    private func menu(_ t: Tab, _ title: String) -> Bool {
        guard let item = controller.tabMenu(for: t).items.first(where: { $0.title == title }), item.isEnabled,
              let action = item.action else { return false }
        return NSApp.sendAction(action, to: item.target, from: item)
    }

    private func tab(_ number: Int) -> Tab? { controller.tabs.first { n($0) == number } }

    func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in
            print("pin-test: FAIL timed out"); self?.failures += 1; self?.finish()
        }
        // Tabs 0…4, asleep except the one in front (no network needed for them).
        controller.open(url(0), typed: true)
        for i in 1...4 {
            controller.makeTab(selecting: false, restoring: closed(i))
        }
        after(1.5) { [self] in pinning() }
    }

    private func pinning() {
        guard let t3 = tab(3), let t1 = tab(1) else { check(false, "five tabs"); return finish() }
        check(order == [0, 1, 2, 3, 4] && !pins.contains(true), "five tabs, none pinned")
        check(controller.tabMenu(for: t3).items.contains { $0.title == "Pin Tab" }, "the tab menu offers Pin Tab")
        check(menu(t3, "Pin Tab") && order == [3, 0, 1, 2, 4] && pins == [true, false, false, false, false],
              "Pin Tab moves the tab to the left, pinned (\(order))")
        check(menu(t1, "Pin Tab") && order == [3, 1, 0, 2, 4], "a second pinned tab goes after the first (\(order))")
        let b = controller.tabButtonsForTest
        check(b.count == 5 && b[0].title == "C" && b[1].title == "A", "pinned tabs show one letter (\(b.prefix(2).map(\.title)))")
        check(b.first?.toolTip?.hasPrefix("Charlie") == true, "the full title is in the tooltip")
        check(b.first?.accessibilityLabel() == "Charlie, pinned", "VoiceOver reads the title and that it is pinned")
        check(t3.activity(id: 0, isCurrent: false).isPinned, "a pinned tab never counts as idle for tab sleep")
        check(b.count == 5 && b[2].title.count > 1, "the other tabs keep their titles")
        check(controller.tabMenu(for: t3).items.contains { $0.title == "Unpin Tab" }, "a pinned tab's menu offers Unpin Tab")
        shoot(suffix: "-pinned") { [self] in inserting() }
    }

    private func inserting() {
        // A tab asked for at the front (a popup of a pinned tab opens at its right).
        controller.makeTab(selecting: false, at: 0, restoring: closed(5))
        check(order == [3, 1, 5, 0, 2, 4], "a new tab asked for inside the pinned block goes right after it (\(order))")
        controller.makeTab(selecting: false, restoring: closed(6))
        check(order.last == 6, "a new tab still opens at the end")
        guard let t0 = tab(0), let t3 = tab(3) else { return finish() }
        controller.duplicate(t3)
        check(order == [3, 1, 3, 5, 0, 2, 4, 6] && pins == [true, true] + Array(repeating: false, count: 6),
              "Duplicate of a pinned tab is a normal tab, right after the block (\(order))")
        if let copy = controller.tabs.dropFirst(2).first { controller.close(copy, remember: false) }
        controller.select(t0)
        // From an unpinned tab: everything else but the pinned tabs closes.
        check(menu(t0, "Close Other Tabs") && order == [3, 1, 0], "Close Other Tabs keeps the pinned tabs (\(order))")
        controller.makeTab(selecting: false, restoring: closed(7))
        check(menu(t3, "Close Tabs to the Right") && order == [3, 1], "Close Tabs to the Right from a pinned tab closes only unpinned ones (\(order))")
        let right = controller.tabMenu(for: t3).items.first { $0.title == "Close Tabs to the Right" }
        let others = controller.tabMenu(for: t3).items.first { $0.title == "Close Other Tabs" }
        check(right?.isEnabled == false && others?.isEnabled == false, "with only pinned tabs left, both are greyed out")
        reopening()
    }

    private func reopening() {
        controller.makeTab(selecting: false, restoring: closed(8))
        guard let t3 = tab(3) else { return finish() }
        controller.close(t3)
        check(order == [1, 8] && pins == [true, false], "closing a pinned tab closes it (\(order))")
        controller.reopenClosedTab(nil)
        check(order == [3, 1, 8] && pins == [true, true, false], "⌘⇧T brings it back pinned, in its place (\(order))")
        session()
    }

    private func session() {
        let w = controller.sessionWindow()
        check(w.tabs.map { $0.pinned == true } == [true, true, false], "the session file keeps the pin")
        guard let data = try? SessionSnapshot(windows: [w]).encoded(), let back = SessionSnapshot.decode(data)?.windows.first else {
            check(false, "session round trip"); return finish()
        }
        let restored = BrowserWindowController(initialURL: nil, restoring: back)
        check(restored.tabs.map(\.isPinned) == [true, true, false] && restored.tabs.map(n) == [3, 1, 8],
              "a restored window has its pinned tabs, first")
        restored.tabs.forEach { restored.close($0, remember: false) }
        // A file with a pinned tab after the others (edited, or older): it
        // comes first and the selection follows it.
        let mixed = SessionSnapshot.Window(tabs: [
            .init(url: url(1).absoluteString, title: "Alpha"), .init(url: url(2).absoluteString, title: "Bravo", pinned: true),
        ], selected: 1)
        if let data = try? SessionSnapshot(windows: [mixed]).encoded(), let w2 = SessionSnapshot.decode(data)?.windows.first {
            let r2 = BrowserWindowController(initialURL: nil, restoring: w2)
            check(r2.tabs.map(n) == [2, 1] && r2.tabs.map(\.isPinned) == [true, false] && r2.current === r2.tabs.first,
                  "a file with the pinned tab last restores it first, still selected (\(r2.tabs.map(n)))")
            r2.tabs.forEach { r2.close($0, remember: false) }
        } else { check(false, "mixed session decodes") }
        unpinning()
    }

    private func unpinning() {
        guard let t3 = tab(3) else { return finish() }
        check(menu(t3, "Unpin Tab") && order == [1, 3, 8] && pins == [true, false, false], "Unpin moves it to the start of the other tabs (\(order))")
        check(controller.tabButtonsForTest[1].title.count > 1, "and it shows its title again")
        finish()
    }

    private func finish() {
        print("pin-test: \(failures == 0 ? "ALL PASS" : "\(failures) FAILED")")
        let code: Int32 = failures == 0 ? 0 : 1
        DispatchQueue.main.async { exit(code) }
    }

    private func shoot(suffix: String, then: @escaping () -> Void) {
        let url = URL(fileURLWithPath: output.deletingPathExtension().path + suffix + ".png")
        SelfTest.writeWindowPNG(of: controller, to: url) { error in
            if let error { print("pin-test: screenshot failed \(error)") } else { print("pin-test: wrote \(url.path)") }
            then()
        }
    }

    private func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }
}
