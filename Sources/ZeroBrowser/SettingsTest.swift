import AppKit
import BrowserCore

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
        let own = AppSettings.testSuite.flatMap { d.persistentDomain(forName: $0) } ?? [:]
        check(own["httpsOnly"] as? Bool == true && own["saveHistory"] as? Bool == true && own["restoreSession"] as? Bool == true
              && own["tabSuspendMinutes"] as? Double == 10, "the suite holds every setting at its default (the real values can't show through)")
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
        check(collapsed > 150 && collapsed < 330, "the window fits the pane: \(collapsed)")
        g.advancedToggle.performClick(nil)
        check(!g.advanced.isHidden && (settings.window?.frame.height ?? 0) > collapsed + 40, "the disclosure shows Advanced and the window grows")
        g.bookmarksBar.performClick(nil)
        check(BookmarksBarSetting.isShown, "the checkbox shows the bookmarks bar")
        BookmarksBarSetting.isShown = false
        check(g.bookmarksBar.state == .off, "⇧⌘B elsewhere updates the checkbox")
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
            shoot("-privacy") { [self] in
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
        }
    }

    private func turnOffHistory(_ p: PrivacySettingsPane) {
        p.history.performClick(nil)
        after(0.5) { [self] in
            guard let sheet = settings.window?.attachedSheet else { check(false, "the sheet came back"); return finish() }
            settings.window?.endSheet(sheet, returnCode: .alertFirstButtonReturn)
            after(0.8) { [self] in
                check(!BrowserSettings.isOn(.saveHistory, in: d) && p.history.state == .off, "Turn Off saves history off")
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

    private func https(_ p: PrivacySettingsPane) {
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
