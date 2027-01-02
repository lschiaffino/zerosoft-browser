import AppKit
import BrowserCore
import WebKit

/// `ZeroBrowser --settings-test out.png http://127.0.0.1:PORT/index.html
///  --session-file S --history-file H --zoom-file Z` (serve Tests/PrivatePages).
///
/// Settings are read from a throwaway defaults suite (every test mode), and
/// the session, history and zoom files are throwaway ones (the real ones are
/// refused): the test never changes the user's settings or data.
///
/// ⌘, opens one Settings window (a second ⌘, reuses it); every switch shows
/// the suite and writes it; Advanced starts collapsed; tab sleep keeps a
/// custom value and applies to the suspender; turning session restore off
/// deletes the session file and on writes it again; turning history off asks
/// first (Return = Cancel), Cancel keeps it, Turn Off empties it and deletes
/// the history and zoom files, and visits made while off are not kept;
/// "Remove history items" starts at three months; a shorter period that would
/// remove pages asks first (Return = Cancel, Escape cancels and keeps them),
/// Remove drops old pages and old zooms from memory and disk and keeps recent
/// ones, the hourly check is armed and removes what ages past the period (and
/// set-aside copies last saved before it), a
/// longer period applies without asking, a `defaults write` value shows as is;
/// HTTPS-Only applies to normal and private windows at once; ⌘W closes.
/// Screenshots of each pane and the sheet. Exits 0 only if all pass.
final class SettingsTest {
    let output: URL
    let page: URL
    let sessionFile: URL, historyFile: URL, zoomFile: URL
    private var wc: BrowserWindowController!
    private var priv: BrowserWindowController!
    private var failures = 0
    private var app: AppDelegate? { NSApp.delegate as? AppDelegate }
    private var settings: SettingsWindowController { .shared }
    private var d: UserDefaults { AppSettings.defaults }

    init(output: URL, page: URL, sessionFile: URL, historyFile: URL, zoomFile: URL) {
        self.output = output
        self.page = TestPages.fresh(page)
        self.sessionFile = sessionFile
        self.historyFile = historyFile
        self.zoomFile = zoomFile
    }

    private func check(_ ok: Bool, _ name: String) {
        print("settings-test: \(ok ? "PASS" : "FAIL") \(name)")
        if !ok { failures += 1 }
    }

    private func exists(_ u: URL) -> Bool { FileManager.default.fileExists(atPath: u.path) }

    func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) { [weak self] in
            print("settings-test: FAIL timed out"); self?.failures += 1; self?.finish()
        }
        check(AppSettings.defaults !== UserDefaults.standard, "test mode reads a throwaway settings suite, not the real one")
        check(!HistoryMenu.websiteDataStore().isPersistent, "Manage Website Data… and Clear History's data option use an in-memory store in tests")
        let own = AppSettings.testSuite.flatMap { d.persistentDomain(forName: $0) } ?? [:]
        check(own["httpsOnly"] as? Bool == true && own["saveHistory"] as? Bool == true && own["restoreSession"] as? Bool == true
              && own["tabSuspendMinutes"] as? Double == 10 && own["historyDays"] as? Int == 90, "the suite holds every setting at its default (the real values can't show through)")
        wc = app?.windows.first
        guard wc != nil else { check(false, "a browser window is open"); return finish() }
        wc.window?.setFrameOrigin(NSPoint(x: 40, y: 40))
        priv = BrowserWindowController(initialURL: nil, mode: .private)
        app?.show(priv)
        wc.window?.makeKeyAndOrderFront(nil)
        load(page) { [self] in
            HistoryManager.shared.whenLoaded { [self] in
                check(HistoryManager.shared.enabled && HistoryManager.shared.history.count >= 1, "history is on and kept the visit")
                SessionManager.shared.saveNow()
                check(exists(sessionFile), "the session was saved")
                wc.zoom(.zoomIn)
                after(1.0) { [self] in
                    check(abs((wc.current?.liveWebView?.pageZoom ?? 1) - 1) > 0.01, "the page is zoomed")
                    openSettings()
                }
            }
        }
    }

    private func openSettings() {
        check(exists(zoomFile), "zoom was saved")
        guard let item = menuItem(key: ","), let action = item.action else { check(false, "the app menu has Settings… (⌘,)"); return finish() }
        check(item.title == "Settings…" && item.keyEquivalentModifierMask == .command, "the app menu has Settings… on ⌘,")
        NSApp.sendAction(action, to: item.target, from: item)
        after(0.6) { [self] in
            let w = settings.window
            // Key only when the app is frontmost (another app may be, on a shared Mac).
            check(w?.isVisible == true && (w?.isKeyWindow == true || !NSApp.isActive), "⌘, shows Settings (key when the app is active: \(NSApp.isActive))")
            NSApp.sendAction(action, to: item.target, from: item)
            after(0.3) { [self] in
                check(NSApp.windows.filter { $0 is SettingsWindow && $0.isVisible }.count == 1, "a second ⌘, reuses the one window")
                general()
            }
        }
    }

    private func general() {
        let g = settings.general
        check(g.restore.state == .on && g.bookmarksBar.state == .off, "General shows restore on and the bookmarks bar off (defaults)")
        check(g.advanced.isHidden && g.advancedToggle.state == .off, "Advanced starts collapsed")
        check(g.sleep.titleOfSelectedItem == "After 10 minutes", "tab sleep shows the default: \(g.sleep.titleOfSelectedItem ?? "nil")")
        // A value set by `defaults write` shows as is.
        d.set(7, forKey: "tabSuspendMinutes")
        g.refresh()
        check(g.sleep.titleOfSelectedItem == "After 7 minutes", "a custom tab sleep value shows as is: \(g.sleep.titleOfSelectedItem ?? "nil")")
        g.sleep.selectItem(withTitle: "After 30 minutes")
        g.chooseSleep(g.sleep)
        check(BrowserSettings.sleepMinutes(in: d) == 30 && TabSuspender.policy.idleTimeout == 1800, "choosing 30 minutes reaches the suspender")
        g.sleep.selectItem(withTitle: "Never")
        g.chooseSleep(g.sleep)
        check(TabSuspender.policy.idleTimeout == nil, "Never turns the idle timer off")
        let collapsed = settings.window?.frame.height ?? 0
        // Four rows above Advanced since Auto-Play (388 pt).
        check(collapsed > 150 && collapsed < 400, "the window fits the pane: \(collapsed)")
        g.advancedToggle.performClick(nil)
        check(!g.advanced.isHidden && (settings.window?.frame.height ?? 0) > collapsed + 40, "the disclosure shows Advanced and the window grows")
        g.bookmarksBar.performClick(nil)
        check(BookmarksBarSetting.isShown, "the checkbox shows the bookmarks bar")
        BookmarksBarSetting.isShown = false
        check(g.bookmarksBar.state == .off, "⇧⌘B elsewhere updates the checkbox")
        check(g.printBackgrounds.state == .off, "Print backgrounds starts off, as in Safari and Chrome")
        g.printBackgrounds.performClick(nil)
        check(BrowserSettings.printBackgrounds(in: d), "ticking Print backgrounds is saved")
        g.printBackgrounds.performClick(nil)
        check(!BrowserSettings.printBackgrounds(in: d), "unticking it is saved")
        check(g.switchToNewTabs.state == .off, "Switch to new tabs starts off, as in Safari")
        g.switchToNewTabs.performClick(nil)
        check(BrowserSettings.switchToNewTabs(in: d) && BrowserWindowController.switchesToNewTabs, "ticking Switch to new tabs is saved and read by the windows")
        g.switchToNewTabs.performClick(nil)
        check(!BrowserSettings.switchToNewTabs(in: d), "unticking it is saved")
        after(0.4) { [self] in
            shoot("-general") { [self] in
                g.restore.performClick(nil)
                after(0.4) { [self] in
                    check(!BrowserSettings.isOn(.restoreSession, in: d) && !SessionManager.shared.enabled, "restore off is saved and applies now")
                    check(!exists(sessionFile), "turning restore off forgets the last session (file deleted)")
                    g.restore.performClick(nil)
                    after(1.6) { [self] in
                        check(SessionManager.shared.enabled && exists(sessionFile), "restore back on saves the session again")
                        privacy()
                    }
                }
            }
        }
    }

    private func privacy() {
        settings.select(1)
        let p = settings.privacy
        check(p.history.state == .on && p.httpsOnly.state == .on, "Privacy shows history and HTTPS-Only on")
        after(0.4) { [self] in
            shoot("-privacy") { [self] in retention(p) }
        }
    }

    private func dated(_ key: String) -> URL {
        var c = URLComponents(url: page, resolvingAgainstBaseURL: false)!
        c.queryItems = (c.queryItems ?? []) + [URLQueryItem(name: key, value: "1")]
        return c.url!
    }

    private func historyFileHas(_ url: URL) -> Bool {
        guard let data = try? Data(contentsOf: historyFile), let h = History.decode(data, now: Date()) else { return false }
        return History.key(url).map { h.entries[$0] != nil } ?? false
    }

    private func choose(_ popup: NSPopUpButton, _ title: String, _ p: PrivacySettingsPane) {
        popup.selectItem(withTitle: title)
        p.chooseKeepFor(popup)
    }

    /// Settings ▸ Privacy ▸ "Remove history items".
    private func retention(_ p: PrivacySettingsPane) {
        let mgr = HistoryManager.shared
        let k = p.keepFor!
        check(k.titleOfSelectedItem == "After three months" && k.isEnabled, "Remove history items shows three months: \(k.titleOfSelectedItem ?? "nil")")
        check(k.itemTitles == ["After one day", "After one week", "After two weeks", "After one month", "After three months"], "the choices: \(k.itemTitles)")
        check(mgr.expiryTimer?.isValid == true && mgr.expiryTimer?.timeInterval == 3600, "the hourly check is armed")
        let old = dated("old"), oldZoomSite = URL(string: "http://old-zoom.example/")!
        mgr.recordForTest(old, at: Date().addingTimeInterval(-3 * 86_400))
        ZoomManager.shared.setForTest(1.25, for: oldZoomSite, at: Date().addingTimeInterval(-3 * 86_400))
        mgr.saveNow(wait: true)
        ZoomManager.shared.flush()
        let total = mgr.history.count
        check(historyFileHas(old) && ZoomManager.shared.factor(for: oldZoomSite) == 1.25, "a page and a zoom from 3 days ago are kept (on disk too)")
        choose(k, "After one day", p)
        after(0.6) { [self] in
            guard let alert = p.expireAlert, let sheet = settings.window?.attachedSheet else {
                check(false, "a shorter period asks first"); return finish()
            }
            check(alert.messageText == "Remove history older than one day?" && alert.informativeText.hasPrefix("1 page "), "the sheet names the period and the count: \(alert.informativeText)")
            check(alert.buttons.count == 2 && alert.buttons[1].keyEquivalent == "\r" && alert.buttons[0].keyEquivalent.isEmpty
                  && alert.buttons[0].hasDestructiveAction, "Return is Cancel; Remove is destructive")
            check(k.titleOfSelectedItem == "After three months" && HistoryManager.keepDays == 90, "while asking, the period stays")
            shootSheet(sheet, "-expire-sheet") { [self] in
                sheet.makeKey()
                if let esc = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: sheet.windowNumber,
                                              context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53) {
                    NSApp.postEvent(esc, atStart: false)
                }
                after(0.4) { [self] in
                    check(settings.window?.attachedSheet == nil, "Escape cancels")
                    if let s = settings.window?.attachedSheet { settings.window?.endSheet(s, returnCode: .alertSecondButtonReturn) }
                    check(HistoryManager.keepDays == 90 && k.titleOfSelectedItem == "After three months" && mgr.history.count == total
                          && ZoomManager.shared.factor(for: oldZoomSite) == 1.25, "Cancel keeps the period, the old page and the old zoom")
                    choose(k, "After one day", p)
                    after(0.5) { [self] in
                        guard let sheet = settings.window?.attachedSheet else { check(false, "the sheet came back"); return finish() }
                        settings.window?.endSheet(sheet, returnCode: .alertFirstButtonReturn)
                        after(0.5) { [self] in removed(p, old: old, oldZoomSite: oldZoomSite, total: total) }
                    }
                }
            }
        }
    }

    private func removed(_ p: PrivacySettingsPane, old: URL, oldZoomSite: URL, total: Int) {
        let mgr = HistoryManager.shared
        let k = p.keepFor!
        check(BrowserSettings.historyDays(in: d) == 1 && k.titleOfSelectedItem == "After one day", "Remove saves one day")
        check(mgr.history.count == total - 1 && History.key(old).map { mgr.history.entries[$0] == nil } == true, "the old page is gone, recent ones stay")
        check(ZoomManager.shared.factor(for: oldZoomSite) == 1 && ZoomManager.shared.factor(for: page) > 1.01, "the old zoom is gone; today's zoom stays")
        mgr.saveNow(wait: true)
        ZoomManager.shared.flush()
        let zoomOnDisk = (try? Data(contentsOf: zoomFile)).flatMap { SiteZoom.decode($0) }
        check(!historyFileHas(old) && historyFileHas(page), "the history file lost the old page and kept today's")
        check(zoomOnDisk?.factor(for: oldZoomSite) == 1 && (zoomOnDisk?.factor(for: page) ?? 1) > 1.01, "the zoom file lost the old zoom and kept today's")
        // The hourly check: a page that ages past the period goes.
        let aging = dated("aging")
        mgr.recordForTest(aging, at: Date().addingTimeInterval(-86_400 - 60))
        check(History.key(aging).map { mgr.history.entries[$0] != nil } == true, "a page just past one day can be recorded")
        mgr.expireOld(now: Date())
        check(History.key(aging).map { mgr.history.entries[$0] == nil } == true, "the hourly check removes a page once it is older than the period")
        // Set-aside copies of an unreadable file: one last saved before the
        // period goes, a newer one stays.
        let dir = historyFile.deletingLastPathComponent()
        let oldCopy = dir.appendingPathComponent("history.bad-1.json"), newCopy = dir.appendingPathComponent("history.bad-2.json")
        for u in [oldCopy, newCopy] { try? Data("{}".utf8).write(to: u) }
        try? FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-3 * 86_400)], ofItemAtPath: oldCopy.path)
        mgr.expireOld(now: Date())
        mgr.saveNow(wait: true) // waits for the file queue
        check(!exists(oldCopy) && exists(newCopy), "a set-aside copy older than the period is deleted, a newer one kept")
        try? FileManager.default.removeItem(at: newCopy)
        // A longer period removes nothing: no question.
        choose(k, "After one week", p)
        after(0.4) { [self] in
            check(settings.window?.attachedSheet == nil && BrowserSettings.historyDays(in: d) == 7, "a longer period applies without asking")
            d.set(3, forKey: "historyDays")
            p.refresh()
            check(k.titleOfSelectedItem == "After 3 days", "a custom period shows as is: \(k.titleOfSelectedItem ?? "nil")")
            choose(k, "After three months", p)
            check(HistoryManager.keepDays == 90, "back to three months")
            historyToggle(p)
        }
    }

    private func historyToggle(_ p: PrivacySettingsPane) {
        p.history.performClick(nil)
        after(0.6) { [self] in
            guard let alert = p.historyAlert, let sheet = settings.window?.attachedSheet else {
                check(false, "turning history off asks first"); return finish()
            }
            check(p.history.state == .on && HistoryManager.shared.enabled, "while asking, history stays on")
            check(alert.buttons.count == 2 && alert.buttons[1].keyEquivalent == "\r" && alert.buttons[0].keyEquivalent.isEmpty
                  && alert.buttons[0].hasDestructiveAction, "Return is Cancel; Turn Off is destructive")
            shootSheet(sheet, "-history-sheet") { [self] in
                // Escape cancels (through the app's event dispatch, like a key press).
                sheet.makeKey()
                if let esc = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: sheet.windowNumber,
                                              context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53) {
                    NSApp.postEvent(esc, atStart: false) // the real path: local monitors see it
                }
                after(0.4) { [self] in
                    check(settings.window?.attachedSheet == nil, "Escape cancels the sheet")
                    if let s = settings.window?.attachedSheet { settings.window?.endSheet(s, returnCode: .alertSecondButtonReturn) }
                    check(BrowserSettings.isOn(.saveHistory, in: d) && HistoryManager.shared.enabled
                          && HistoryManager.shared.history.count >= 1 && p.history.state == .on, "Cancel keeps history")
                    HistoryManager.shared.saveNow(wait: true)
                    check(exists(historyFile), "history file on disk before turning off")
                    turnOffHistory(p)
                }
            }
        }
    }

    private func turnOffHistory(_ p: PrivacySettingsPane) {
        p.history.performClick(nil)
        after(0.5) { [self] in
            guard let sheet = settings.window?.attachedSheet else { check(false, "the sheet came back"); return finish() }
            settings.window?.endSheet(sheet, returnCode: .alertFirstButtonReturn)
            after(0.8) { [self] in
                check(!BrowserSettings.isOn(.saveHistory, in: d) && p.history.state == .off, "Turn Off saves history off")
                check(!p.keepFor.isEnabled, "with history off, Remove history items is disabled")
                check(!HistoryManager.shared.enabled && HistoryManager.shared.history.isEmpty, "history is emptied in memory")
                check(!exists(historyFile), "the history file is deleted")
                check(!exists(zoomFile), "the zoom file is deleted too")
                check(ZoomManager.shared.zoom.sites.isEmpty && abs((wc.current?.liveWebView?.pageZoom ?? 0) - 1) < 0.01,
                      "zoom levels are forgotten in memory and the open page is back to 100%")
                var c = URLComponents(url: page, resolvingAgainstBaseURL: false)!
                c.queryItems = (c.queryItems ?? []) + [URLQueryItem(name: "off", value: "1")]
                load(c.url!) { [self] in
                    check(HistoryManager.shared.history.isEmpty, "a visit while history is off is not kept")
                    p.history.performClick(nil)
                    after(0.3) { [self] in
                        check(BrowserSettings.isOn(.saveHistory, in: d) && HistoryManager.shared.enabled && settings.window?.attachedSheet == nil,
                              "turning history back on needs no confirmation")
                        check(p.keepFor.isEnabled, "and Remove history items is enabled again")
                        HistoryManager.shared.whenLoaded { [self] in
                            load(page) { [self] in
                                check(HistoryManager.shared.history.count == 1, "history starts fresh and keeps new visits: \(HistoryManager.shared.history.count)")
                                https(p)
                            }
                        }
                    }
                }
            }
        }
    }

    /// Allow Web Inspector: off at first; on, the normal window's pages
    /// become inspectable at once, the private window's never; off again.
    private func inspector(_ then: @escaping () -> Void) {
        let g = settings.general
        let normal = wc.tabs.compactMap(\.liveWebView), secret = priv.tabs.compactMap(\.liveWebView)
        check(!normal.isEmpty && !secret.isEmpty, "control: both windows have a live page")
        check(g.webInspector.state == .off && normal.allSatisfy { !$0.isInspectable } && secret.allSatisfy { !$0.isInspectable },
              "Allow Web Inspector starts off and no page is inspectable")
        g.webInspector.performClick(nil)
        check(BrowserSettings.allowsWebInspector(in: d), "ticking Allow Web Inspector is saved")
        check(normal.allSatisfy(\.isInspectable), "the open pages of a normal window become inspectable at once")
        check(secret.allSatisfy { !$0.isInspectable }, "a private window's pages never do")
        priv.newTab(nil)
        check(priv.current?.liveWebView?.isInspectable == false, "nor does a new tab in the private window")
        priv.closeTab(nil)
        guard let first = wc.current else { check(false, "a tab in the normal window"); return then() }
        wc.newTab(nil)
        check(wc.current?.liveWebView?.isInspectable == true, "a new tab's page is inspectable too")
        // The first tab, now in the background, sleeps and wakes.
        first.suspend(canSleep: { true }) { [self] slept in
            check(slept && first.liveWebView == nil, "control: the background tab went to sleep")
            wc.select(first)
            check(first.liveWebView?.isInspectable == true, "a tab waking from sleep is inspectable")
            if let extra = wc.tabs.last, extra !== first { wc.close(extra) }
            g.webInspector.performClick(nil)
            check(!BrowserSettings.allowsWebInspector(in: d) && wc.tabs.compactMap(\.liveWebView).allSatisfy { !$0.isInspectable },
                  "unticking it turns inspection off for the open pages")
            after(0.5, then)
        }
    }

    private func https(_ p: PrivacySettingsPane) {
        inspector { [self] in httpsChecks(p) }
    }

    private func httpsChecks(_ p: PrivacySettingsPane) {
        let http = URL(string: "http://plain-\(UUID().uuidString.prefix(8).lowercased()).example/")!
        check(wc.exceptions.https.enabled && priv.exceptions.https.enabled, "HTTPS-Only on in both windows")
        p.httpsOnly.performClick(nil)
        check(!BrowserSettings.isOn(.httpsOnly, in: d), "HTTPS-Only off is saved")
        check(!wc.exceptions.https.enabled && !priv.exceptions.https.enabled && wc.exceptions.https.decide(http, upgrading: []) == .allow,
              "HTTPS-Only off applies to the open normal and private windows")
        p.httpsOnly.performClick(nil)
        check(wc.exceptions.https.enabled && priv.exceptions.https.enabled && wc.exceptions.https.decide(http, upgrading: []) != .allow,
              "HTTPS-Only back on applies again")
        // ⌘W closes Settings.
        let w = settings.window!
        if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: w.windowNumber,
                                    context: nil, characters: "w", charactersIgnoringModifiers: "w", isARepeat: false, keyCode: 13) {
            _ = w.performKeyEquivalent(with: e)
        }
        after(0.3) { [self] in
            check(!w.isVisible, "⌘W closes Settings")
            check(app?.windows.count == 2, "browser windows are untouched")
        check(!exists(zoomFile),
              "zooms from before Turn Off never come back to disk")
            finish()
        }
    }

    private func finish() {
        print("settings-test: \(failures == 0 ? "ALL PASS" : "\(failures) FAILED")")
        let code: Int32 = failures == 0 ? 0 : 1
        AppSettings.cleanUpTestSuite()
        DispatchQueue.main.async { exit(code) }
    }

    // MARK: Helpers

    private func menuItem(key: String) -> NSMenuItem? {
        NSApp.mainMenu?.items.first?.submenu?.items.first { $0.keyEquivalent == key }
    }

    private func shoot(_ suffix: String, then: @escaping () -> Void) {
        guard let w = settings.window else { then(); return }
        shootSheet(w, suffix, then: then)
    }

    private func shootSheet(_ w: NSWindow, _ suffix: String, then: @escaping () -> Void) {
        let url = URL(fileURLWithPath: output.deletingPathExtension().path + suffix + ".png")
        if WindowShot.write(w, to: url) { print("settings-test: wrote \(url.path)") } else { print("settings-test: screenshot failed \(suffix)") }
        then()
    }

    private func load(_ url: URL, then: @escaping () -> Void) {
        var done = false
        wc.onFinishLoad = { [weak self, weak wc] _ in
            guard !done else { return }
            done = true
            wc?.onFinishLoad = nil
            self?.after(0.4, then)
        }
        wc.open(url, typed: true)
    }

    private func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }
}

/// A PNG of a native window (no web view), drawn in the window's own
/// appearance so dark mode text and backgrounds come out right.
enum WindowShot {
    static func write(_ window: NSWindow, to url: URL) -> Bool {
        guard let view = window.contentView?.superview ?? window.contentView else { return false }
        var data: Data?
        window.effectiveAppearance.performAsCurrentDrawingAppearance {
            view.layoutSubtreeIfNeeded()
            let bounds = view.bounds
            guard let rep = view.bitmapImageRepForCachingDisplay(in: bounds) else { return }
            // Known limit: in dark mode, live vibrancy (the selected toolbar
            // item, alert sheets) still caches as a light blob.
            view.cacheDisplay(in: bounds, to: rep)
            // Vibrant (behind-window) areas cache as transparent: put the
            // window background under them, resolved in this appearance.
            guard let out = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: rep.pixelsWide, pixelsHigh: rep.pixelsHigh,
                                             bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                             colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
            out.size = bounds.size
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: out)
            NSColor.windowBackgroundColor.setFill()
            NSRect(origin: .zero, size: bounds.size).fill()
            rep.draw(in: NSRect(origin: .zero, size: bounds.size), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            NSGraphicsContext.restoreGraphicsState()
            data = out.representation(using: .png, properties: [:])
        }
        guard let data else { return false }
        return (try? data.write(to: url)) != nil
    }
}
