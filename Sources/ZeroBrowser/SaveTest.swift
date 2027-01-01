import AppKit
import BrowserCore
import WebKit

/// `ZeroBrowser --save-dir DIR --save-test out.png http://127.0.0.1:PORT/index.html`
/// (serve Tests/PrintPages). Checks File ▸ Save As… (⌘S): the menu item and
/// when it's greyed out (start page, a sheet up, a crashed tab), the save
/// sheet's safe name and its Format popup swapping the extension, a Web
/// Archive whose main resource is the page, Page Source equal to the bytes
/// the server sent (not the live DOM), quarantine on every saved file, an
/// older file replaced, no temporary file left, a page that changed under
/// the sheet writing nothing, and a text page saved as .txt. Prints
/// PASS/FAIL per check, exits 0 only if all pass.
final class SaveTest {
    let controller: BrowserWindowController
    let output: URL
    let page: URL
    let dir: URL
    private var failures = 0

    init(controller: BrowserWindowController, output: URL, page: URL, dir: URL) {
        self.controller = controller
        self.output = output
        self.page = TestPages.fresh(page)
        self.dir = dir
    }

    private func check(_ ok: Bool, _ name: String) {
        print("save-test: \(ok ? "PASS" : "FAIL") \(name)")
        if !ok { failures += 1 }
    }

    private var fileMenu: NSMenu? { NSApp.mainMenu?.items.first { $0.submenu?.title == "File" }?.submenu }
    private func item(_ title: String) -> NSMenuItem? { fileMenu?.items.first { $0.title == title } }
    private var canSave: Bool { item("Save As…").map { controller.validateMenuItem($0) } ?? false }

    private func load(_ url: URL, then next: @escaping () -> Void) {
        controller.onFinishLoad = { [weak self] _ in
            self?.controller.onFinishLoad = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: next)
        }
        controller.open(url, typed: true)
    }

    private func archive(_ done: @escaping (BrowserWindowController.SavedPage?) -> Void) {
        guard let wv = controller.current?.liveWebView else { return done(nil) }
        controller.readForSave(wv, done)
    }

    private func serverBytes(_ url: URL, _ done: @escaping (Data?) -> Void) {
        let s = URLSession(configuration: .ephemeral)
        s.dataTask(with: url) { data, _, _ in DispatchQueue.main.async { done(data) } }.resume()
    }

    private func popup(in view: NSView?) -> NSPopUpButton? {
        guard let view else { return nil }
        if let p = view as? NSPopUpButton { return p }
        for v in view.subviews { if let p = popup(in: v) { return p } }
        return nil
    }

    func run() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) { [weak self] in
            print("save-test: FAIL timed out"); self?.failures += 1; self?.finish()
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let s = item("Save As…")
        check(s?.keyEquivalent == "s" && s?.keyEquivalentModifierMask == .command, "File ▸ Save As… is ⌘S")
        check(!canSave, "greyed out on the start page (not a web page)")
        load(page) { [self] in sheet() }
    }

    /// The real menu action: the save sheet with its name and Format popup.
    private func sheet() {
        check(canSave, "enabled on a loaded page")
        controller.savePageAs(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [self] in
            let panel = controller.window?.attachedSheet as? NSSavePanel
            check(panel != nil, "Save As… shows a save sheet")
            check(panel?.nameFieldStringValue == "Invoice fdp.app.webarchive",
                  "it suggests a safe name, as a Web Archive (got \(panel?.nameFieldStringValue.debugDescription ?? "nil"))")
            check(!canSave, "greyed out while the sheet is up")
            let p = popup(in: panel?.accessoryView)
            check(p?.itemTitles == ["Web Archive", "Page Source"], "Format popup offers Web Archive and Page Source (got \(p?.itemTitles ?? []))")
            check(p?.itemArray.allSatisfy(\.isEnabled) == true, "both formats offered for an HTML page")
            if let p, let panel {
                p.selectItem(withTag: PageSave.Format.pageSource.rawValue)
                _ = p.sendAction(p.action, to: p.target)
                check(panel.nameFieldStringValue == "Invoice fdp.app.html", "Page Source swaps the extension to .html (got \(panel.nameFieldStringValue))")
                check(panel.allowedContentTypes == [.html], "and the file type to HTML")
                panel.nameFieldStringValue = "My receipt.html"
                p.selectItem(withTag: PageSave.Format.webArchive.rawValue)
                _ = p.sendAction(p.action, to: p.target)
                check(panel.nameFieldStringValue == "My receipt.webarchive", "a typed name keeps its words when the format changes (got \(panel.nameFieldStringValue))")
                // The save sheet itself draws in another process (it caches
                // blank): the Format row we add to it is drawn here.
                let shot = dir.appendingPathComponent("save-format.png")
                if let row = panel.accessoryView, Self.draw(row, in: controller.window, to: shot) { print("save-test: wrote \(shot.path)") }
                // Cancel with Page Source picked: not remembered.
                p.selectItem(withTag: PageSave.Format.pageSource.rawValue)
                _ = p.sendAction(p.action, to: p.target)
                controller.window?.endSheet(panel, returnCode: .cancel)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in
                check(BrowserWindowController.lastSaveFormat == .webArchive, "Cancel doesn't change the remembered format")
                check(canSave, "enabled again after Cancel")
                write()
            }
        }
    }

    private func quarantined(_ url: URL) -> Bool {
        let props = (try? url.resourceValues(forKeys: [.quarantinePropertiesKey]))?.quarantineProperties ?? [:]
        return DownloadTest.quarantine(url) != nil
            && props[kLSQuarantineTypeKey as String] as? String == kLSQuarantineTypeWebDownload as String
            && props[kLSQuarantineAgentNameKey as String] as? String == "zerosoft browser"
            && props[kLSQuarantineDataURLKey as String] == nil && props[kLSQuarantineOriginURLKey as String] == nil
    }

    /// The step after the sheet's Save, with the chosen file.
    private func write() {
        guard let tab = controller.current else { check(false, "tab"); return finish() }
        archive { [self] data in
            guard let data else { check(false, "WebKit made a web archive"); return finish() }
            let shown = shownPage(tab)
            check(data.source != nil, "WebKit gave the page's bytes as received")
            let a = dir.appendingPathComponent("page.webarchive")
            try? Data("old".utf8).write(to: a)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: a.path)
            check(controller.finishSave(of: shown, data, format: .webArchive, to: a) == nil, "Web Archive saved")
            let saved = (try? Data(contentsOf: a)) ?? Data()
            let main = PageSave.mainResource(ofArchive: saved)
            check(main?.url == tab.url?.absoluteString, "its main resource is the page (got \(main?.url ?? "nil"))")
            check(main?.mimeType == "text/html", "as HTML")
            check(main.map { String(decoding: $0.data, as: UTF8.self).contains("PRINTMARKER-7Q4") } == true, "with the page's text")
            check(quarantined(a), "the web archive is quarantined as a web download, with no address recorded")
            let mode = (try? FileManager.default.attributesOfItem(atPath: a.path))?[.posixPermissions] as? NSNumber
            check(mode?.intValue == 0o600, "the replaced file keeps its permissions (got \(String(mode?.intValue ?? -1, radix: 8)))")
            serverBytes(page) { [self] sent in
                let h = dir.appendingPathComponent("page.html")
                check(controller.finishSave(of: shown, data, format: .pageSource, to: h) == nil, "Page Source saved")
                let src = (try? Data(contentsOf: h)) ?? Data()
                check(sent != nil && src == sent, "Page Source is exactly what the server sent (\(src.count) vs \(sent?.count ?? -1) bytes)")
                check(!String(decoding: src, as: UTF8.self).contains("<h3>Line item 1</h3>"), "not the live DOM the page's script built")
                check(quarantined(h), "the source is quarantined too")
                let hm = (try? FileManager.default.attributesOfItem(atPath: h.path))?[.posixPermissions] as? NSNumber
                check(hm.map { $0.intValue & 0o600 == 0o600 && $0.intValue & 0o022 == 0 } == true,
                      "a new file gets the usual permissions (got \(String(hm?.intValue ?? -1, radix: 8)))")
                let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? ["?"]
                check(!names.contains { $0.hasPrefix(".zerosoft-save-") }, "no temporary file left (\(names))")
                changed(tab, data)
            }
        }
    }

    /// The page navigated while the sheet was up: nothing is written.
    private func changed(_ tab: Tab, _ data: BrowserWindowController.SavedPage) {
        let shown = shownPage(tab)
        var c = URLComponents(url: page, resolvingAgainstBaseURL: false)!
        c.queryItems = (c.queryItems ?? []) + [URLQueryItem(name: "moved", value: "1")]
        load(c.url!) { [self] in
            let m = dir.appendingPathComponent("moved.webarchive")
            let problem = controller.finishSave(of: shown, data, format: .webArchive, to: m)
            check(problem != nil && !FileManager.default.fileExists(atPath: m.path),
                  "a page that changed under the sheet writes nothing (\(problem ?? "saved!"))")
            tab.crashNotice = .stopped
            check(!canSave, "greyed out on a crashed tab")
            tab.crashNotice = nil
            text()
        }
    }

    /// A plain-text page: Page Source saves it as .txt.
    private func text() {
        let notes = page.deletingLastPathComponent().appendingPathComponent("notes.txt")
        load(notes) { [self] in
            guard let tab = controller.current else { check(false, "tab"); return finish() }
            archive { [self] data in
                guard let data else { check(false, "web archive of the text page"); return finish() }
                let mime = data.sourceMimeType
                let name = PageSave.suggestedName(title: tab.title, url: tab.url, format: .pageSource, mimeType: mime)
                check(name.hasSuffix(".txt"), "a text page's source is offered as .txt (\(mime ?? "nil"), \(name))")
                serverBytes(notes) { [self] sent in
                    let t = dir.appendingPathComponent(name)
                    check(controller.finishSave(of: shownPage(tab), data, format: .pageSource, to: t) == nil, "text source saved")
                    check(sent != nil && (try? Data(contentsOf: t)) == sent, "byte for byte")
                    load(page) { [self] in
                        SelfTest.writeWindowPNG(of: controller, to: output) { [self] error in
                            if let error { print("save-test: screenshot failed \(error)") } else { print("save-test: wrote \(output.path)") }
                            finish()
                        }
                    }
                }
            }
        }
    }

    private func shownPage(_ tab: Tab) -> BrowserWindowController.ExportedPage { .init(tab) }

    static func draw(_ view: NSView, in window: NSWindow?, to url: URL) -> Bool {
        var data: Data?
        (window?.effectiveAppearance ?? NSApp.effectiveAppearance).performAsCurrentDrawingAppearance {
            view.appearance = window?.effectiveAppearance
            view.layoutSubtreeIfNeeded()
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: rep)
            let img = NSImage(size: view.bounds.size)
            img.lockFocus()
            NSColor.windowBackgroundColor.setFill()
            NSRect(origin: .zero, size: view.bounds.size).fill()
            rep.draw(in: NSRect(origin: .zero, size: view.bounds.size))
            img.unlockFocus()
            data = img.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0) }?.representation(using: .png, properties: [:])
        }
        guard let data else { return false }
        return (try? data.write(to: url)) != nil
    }

    private func finish() {
        print("save-test: \(failures == 0 ? "ALL PASS" : "\(failures) FAILED")")
        let code: Int32 = failures == 0 ? 0 : 1
        DispatchQueue.main.async { exit(code) }
    }
}
