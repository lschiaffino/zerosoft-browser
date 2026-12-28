import AppKit
import BrowserCore
import WebKit

/// `ZeroBrowser --sitedata-test out.png http://127.0.0.1:PORT/index.html`
/// (serve Tests/PrivatePages; `localhost` must reach the same server).
///
/// Everything happens in a private window, whose store is in memory: the
/// user's real cookies are never read or cleared (and SiteDataManager
/// refuses the default store in test modes; checked first).
///
/// Two sites (127.0.0.1 and localhost) each store a cookie and a
/// localStorage mark. Site Info on 127.0.0.1 says what is stored; "Clear
/// Cookies and Site Data…" asks first with Cancel as the default; Cancel
/// keeps everything; Clear removes 127.0.0.1's data only (reloaded, the page
/// reads nothing; localhost still reads its mark). Clear History offers
/// the website data checkbox off by default; unchecked it keeps the data,
/// checked it removes the rest. Settings ▸ Privacy ▸ Manage Website Data…
/// (pointed at the same in-memory store) lists both sites with what they
/// keep, search filters, Remove takes only the selected site, Remove All asks
/// (Return = Cancel, Escape cancels and keeps) and then empties the list.
/// Prints PASS/FAIL per check, exits 0 only if all pass.
final class SiteDataTest {
    let output: URL
    let page: URL
    private var wc: BrowserWindowController!
    private var failures = 0
    private let token = "t" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12).lowercased()
    private var app: AppDelegate? { NSApp.delegate as? AppDelegate }

    init(output: URL, page: URL) {
        self.output = output
        self.page = TestPages.fresh(page)
    }

    private func check(_ ok: Bool, _ name: String) {
        print("sitedata-test: \(ok ? "PASS" : "FAIL") \(name)")
        if !ok { failures += 1 }
    }

    /// The test page on `host` (same port and run query).
    private func url(_ host: String) -> URL {
        var c = URLComponents(url: page, resolvingAgainstBaseURL: false)
        c?.host = host
        return c?.url ?? page
    }

    func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) { [weak self] in
            print("sitedata-test: FAIL timed out"); self?.failures += 1; self?.finish()
        }
        check(!SiteDataManager.allowsDefaultStore, "test mode never clears the real (default) store")
        check(!SiteDataManager.mayClear(.default()), "the default store is refused")
        wc = BrowserWindowController(initialURL: nil, mode: .private)
        app?.show(wc)
        wc.window?.setFrameOrigin(NSPoint(x: 60, y: 60))
        check(!wc.dataStore.isPersistent && SiteDataManager.mayClear(wc.dataStore), "the test window's store is in memory and clearable")
        HistoryMenu.websiteDataStore = { [weak self] in self?.wc.dataStore ?? .nonPersistent() }
        load(url("localhost")) { [self] in
            js("setMark('L\(token)')") { [self] l in
                check(l.contains("L\(token)"), "localhost stored its mark: \(l)")
                load(url("127.0.0.1")) { [self] in
                    js("setMark('I\(token)')") { [self] i in
                        check(i.contains("I\(token)"), "127.0.0.1 stored its mark: \(i)")
                        after(0.5) { self.siteInfo() }
                    }
                }
            }
        }
    }

    private func siteInfo() {
        wc.showSiteInfo(nil)
        after(1.0) { [self] in
            guard let (view, _) = wc.siteInfoForCapture else { check(false, "Site Info opened"); return finish() }
            let summary = find(view, id: "siteDataSummary") as? NSTextField
            let button = find(view, id: "clearSiteData") as? NSButton
            // Cached files may or may not be listed, depending on the load.
            check(summary?.stringValue.hasPrefix("Cookies") == true && summary?.stringValue.contains("stored data") == true
                  && summary?.stringValue.hasSuffix("stored in this private window.") == true,
                  "Site Info says what the site stores: \(summary?.stringValue ?? "nil")")
            check(button?.isEnabled == true && button?.title == "Clear Cookies and Site Data…", "the Clear button is offered")
            shoot("-popover") { [self] in
                button?.performClick(nil)
                after(0.8) { self.sheet(cancelFirst: true) }
            }
        }
    }

    /// The confirmation: Cancel first (nothing goes), then again and Clear.
    private func sheet(cancelFirst: Bool) {
        guard let alert = wc.siteDataAlertForTest, let sheetWindow = wc.window?.attachedSheet else {
            check(false, "the confirmation sheet opened on the window"); return finish()
        }
        check(wc.siteInfoForCapture == nil, "Site Info closed under the sheet")
        check(alert.messageText == "Clear cookies and site data for “127.0.0.1”?", "the sheet names the site: \(alert.messageText)")
        check(alert.buttons.count == 2 && alert.buttons[1].keyEquivalent == "\r" && alert.buttons[0].keyEquivalent.isEmpty,
              "Cancel is the default (Return), Clear has no key: \(alert.buttons.map { $0.keyEquivalent.debugDescription })")
        check(alert.buttons[0].hasDestructiveAction, "Clear is marked destructive")
        let go = { [self] in
            if cancelFirst {
                // Escape, through the real event path: cancels like Return.
                sheetWindow.makeKey()
                if let esc = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: sheetWindow.windowNumber,
                                              context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53) {
                    NSApp.postEvent(esc, atStart: false)
                }
            } else {
                wc.window?.endSheet(sheetWindow, returnCode: .alertFirstButtonReturn)
            }
            after(1.2) { [self] in
                if cancelFirst {
                    check(wc.window?.attachedSheet == nil, "Escape cancels the sheet")
                    if let s = wc.window?.attachedSheet { wc.window?.endSheet(s, returnCode: .alertSecondButtonReturn) }
                }
                names { [self] n in
                    if cancelFirst {
                        check(n.contains("127.0.0.1") && n.contains("localhost"), "Escape (Cancel) keeps both sites' data: \(n.sorted())")
                        wc.showSiteInfo(nil)
                        after(1.0) { [self] in
                            (wc.siteInfoForCapture.flatMap { find($0.0, id: "clearSiteData") } as? NSButton)?.performClick(nil)
                            after(0.8) { self.sheet(cancelFirst: false) }
                        }
                    } else {
                        check(!n.contains("127.0.0.1"), "Clear removed 127.0.0.1's records: \(n.sorted())")
                        check(n.contains("localhost"), "another site's data stays")
                        afterClear()
                    }
                }
            }
        }
        if cancelFirst { shoot("-sheet", then: go) } else { go() }
    }

    private func afterClear() {
        load(url("127.0.0.1")) { [self] in
            js("readMark()") { [self] i in
                check(i == #"{"cookie":"","storage":""}"#, "127.0.0.1 reloaded reads no cookie or storage: \(i)")
                wc.showSiteInfo(nil)
                after(1.0) { [self] in
                    let view = wc.siteInfoForCapture?.0
                    let summary = view.flatMap { find($0, id: "siteDataSummary") } as? NSTextField
                    let button = view.flatMap { find($0, id: "clearSiteData") } as? NSButton
                    // The page load itself may cache files again; cookies and storage are gone.
                    check(summary?.stringValue.contains("Cookies") == false && summary?.stringValue.contains("stored data") == false,
                          "Site Info no longer lists cookies or stored data: \(summary?.stringValue ?? "nil")")
                    _ = button
                    wc.siteInfoPopoverClose()
                    load(url("localhost")) { [self] in
                        js("readMark()") { [self] l in
                            check(l.contains("L\(token)"), "localhost still reads its mark: \(l)")
                            clearHistory()
                        }
                    }
                }
            }
        }
    }

    private func clearHistory() {
        HistoryMenu.shared.clearHistory(nil)
        after(0.8) { [self] in
            guard let alert = HistoryMenu.shared.alertForTest, let sheetWindow = wc.window?.attachedSheet else {
                check(false, "Clear History opened as a sheet"); return finish()
            }
            let box = alert.accessoryView.flatMap { find($0, id: "clearWebsiteData") } as? NSButton
            check(box?.state == .off, "Clear History's website data checkbox is off by default")
            shoot("-history") { [self] in
                wc.window?.endSheet(sheetWindow, returnCode: .alertSecondButtonReturn)
                HistoryMenu.clear(since: nil, websiteData: false) { [self] in
                    after(0.5) { [self] in
                        names { [self] n in
                            check(n.contains("localhost"), "Clear History alone keeps website data: \(n.sorted())")
                            HistoryMenu.clear(since: Date().addingTimeInterval(-3600), websiteData: true) { [self] in
                                names { [self] n in
                                    check(!n.contains("localhost"), "with the box checked, data from the last hour goes: \(n.sorted())")
                                    load(url("localhost")) { [self] in
                                        js("readMark()") { [self] l in
                                            check(l == #"{"cookie":"","storage":""}"#, "localhost reads nothing after it: \(l)")
                                            manage()
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: Manage Website Data

    private func manage() {
        load(url("localhost")) { [self] in
            js("setMark('L\(token)')") { [self] _ in
                load(url("127.0.0.1")) { [self] in
                    js("setMark('I\(token)')") { [self] _ in openManager() }
                }
            }
        }
    }

    private func openManager() {
        let settings = SettingsWindowController.shared
        settings.show()
        settings.select(1)
        let p = settings.privacy
        check(p.manageData?.title == "Manage Website Data…", "Privacy has Manage Website Data…")
        p.openWebsiteData(nil)
        guard let sheet = p.websiteData, let panel = sheet.window else { check(false, "the list opened"); return finish() }
        after(1.0) { [self] in
            check(settings.window?.attachedSheet === panel, "it is a sheet on Settings")
            let names = sheet.rows.map(\.name)
            check(names.contains("127.0.0.1") && names.contains("localhost"), "both sites are listed: \(names)")
            let local = sheet.rows.first { $0.name == "localhost" }
            check(local?.kinds.contains(.cookies) == true && local?.kinds.contains(.storage) == true, "localhost keeps cookies and stored data: \(local?.detail ?? "nil")")
            check(sheet.table.numberOfRows == sheet.rows.count && !sheet.removeButton.isEnabled && sheet.removeAllButton.isEnabled,
                  "the table shows them; Remove waits for a selection; Remove All is on")
            check(sheet.status.stringValue.hasSuffix("websites"), "a count under the list: \(sheet.status.stringValue)")
            sheet.search.stringValue = "LOCAL"
            sheet.applySearch()
            check(sheet.rows.map(\.name) == ["localhost"], "search filters, ignoring case: \(sheet.rows.map(\.name))")
            shootWindow(panel, "-manage") { [self] in
                sheet.table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
                check(sheet.removeButton.isEnabled, "selecting a site enables Remove")
                sheet.onReload = { [self] in
                    sheet.onReload = nil
                    sheet.search.stringValue = ""
                    sheet.applySearch()
                    self.names { [self] n in
                        check(!n.contains("localhost") && n.contains("127.0.0.1"), "Remove took only the selected site: \(n.sorted())")
                        check(!sheet.rows.map(\.name).contains("localhost") && sheet.rows.map(\.name).contains("127.0.0.1"), "and the list follows")
                        removeAll(sheet, panel)
                    }
                }
                sheet.removeSelected(nil)
            }
        }
    }

    private func removeAll(_ sheet: WebsiteDataSheet, _ panel: NSWindow) {
        sheet.removeAll(nil)
        after(0.6) { [self] in
            guard let alert = sheet.removeAllAlert, let question = panel.attachedSheet else { check(false, "Remove All asks first"); return finish() }
            check(alert.buttons.count == 2 && alert.buttons[1].keyEquivalent == "\r" && alert.buttons[0].keyEquivalent.isEmpty
                  && alert.buttons[0].hasDestructiveAction, "Return is Cancel; Remove All is destructive")
            question.makeKey()
            if let esc = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: question.windowNumber,
                                          context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53) {
                NSApp.postEvent(esc, atStart: false)
            }
            after(0.5) { [self] in
                check(panel.attachedSheet == nil, "Escape cancels")
                if let q = panel.attachedSheet { panel.endSheet(q, returnCode: .alertSecondButtonReturn) }
                names { [self] n in
                    check(n.contains("127.0.0.1"), "Cancel keeps the data: \(n.sorted())")
                    sheet.removeAll(nil)
                    after(0.5) { [self] in
                        guard let q = panel.attachedSheet else { check(false, "the question came back"); return finish() }
                        sheet.onReload = { [self] in
                            sheet.onReload = nil
                            names { [self] n in
                                check(n.isEmpty, "Remove All empties the store: \(n.sorted())")
                                check(sheet.rows.isEmpty && !sheet.removeAllButton.isEnabled && sheet.status.stringValue == "No websites keep data on this Mac.",
                                      "the list is empty and says so")
                                shootWindow(panel, "-manage-empty") { [self] in
                                    // Return in the search field filters, never closes.
                                    let editor = panel.fieldEditor(true, for: sheet.search) as? NSTextView
                                    _ = sheet.control(sheet.search, textView: editor ?? NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:)))
                                    check(SettingsWindowController.shared.window?.attachedSheet === panel, "Return in the search field keeps the list open")
                                    panel.makeKey()
                                    panel.makeFirstResponder(sheet.table)
                                    if let esc = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber,
                                                                  context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53) {
                                        NSApp.postEvent(esc, atStart: false)
                                    }
                                    after(0.5) { [self] in
                                        check(SettingsWindowController.shared.window?.attachedSheet == nil, "Escape closes the list")
                                        if SettingsWindowController.shared.window?.attachedSheet != nil { sheet.done(nil) }
                                        finish()
                                    }
                                }
                            }
                        }
                        panel.endSheet(q, returnCode: .alertFirstButtonReturn)
                    }
                }
            }
        }
    }

    private func shootWindow(_ w: NSWindow, _ suffix: String, then: @escaping () -> Void) {
        let url = URL(fileURLWithPath: output.deletingPathExtension().path + suffix + ".png")
        print(WindowShot.write(w, to: url) ? "sitedata-test: wrote \(url.path)" : "sitedata-test: screenshot failed \(suffix)")
        then()
    }

    private func finish() {
        print("sitedata-test: \(failures == 0 ? "ALL PASS" : "\(failures) FAILED")")
        let code: Int32 = failures == 0 ? 0 : 1
        DispatchQueue.main.async { exit(code) }
    }

    // MARK: Helpers

    /// Record names that hold cookies or storage (cache alone is ignored:
    /// loading a page may cache it again).
    private func names(_ then: @escaping (Set<String>) -> Void) {
        wc.dataStore.fetchDataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes()) { records in
            then(Set(records.filter { r in
                SiteData.kinds(ofTypes: r.dataTypes).contains { $0 != .cache }
            }.map(\.displayName)))
        }
    }

    private func find(_ v: NSView, id: String) -> NSView? {
        if v.accessibilityIdentifier() == id { return v }
        for s in v.subviews { if let f = find(s, id: id) { return f } }
        return nil
    }

    private func js(_ script: String, _ then: @escaping (String) -> Void) {
        guard let wv = wc.current?.liveWebView else { then(""); return }
        wv.evaluateJavaScript(script) { v, e in then(v as? String ?? "error: \(e?.localizedDescription ?? "?")") }
    }

    private func shoot(_ suffix: String, then: @escaping () -> Void) {
        let url = URL(fileURLWithPath: output.deletingPathExtension().path + suffix + ".png")
        SelfTest.writeWindowPNG(of: wc, to: url) { error in
            if let error { print("sitedata-test: screenshot failed \(error)") } else { print("sitedata-test: wrote \(url.path)") }
            then()
        }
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
