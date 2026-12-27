import AppKit
import WebKit

/// `ZeroBrowser --dialog-test out.png http://127.0.0.1:PORT/index.html`
/// (serve Tests/DialogPages with `python3 -m http.server --bind :: PORT`, so
/// `localhost` reaches it too: the page embeds itself from there as a
/// cross-origin frame). Drives alert/confirm/prompt and file choosers through
/// the real delegate methods and sheets, and checks what the page gets back.
/// Writes out-alert.png (a dialog) and out.png (the file chooser).
final class DialogTest {
    let controller: BrowserWindowController
    let output: URL
    let page: URL
    private var failures = 0
    private var mainTab: Tab?
    private var pageImage: NSImage?

    init(controller: BrowserWindowController, output: URL, page: URL) {
        self.controller = controller
        self.output = output
        self.page = page
    }

    private func check(_ ok: Bool, _ name: String) {
        print("dialog-test: \(ok ? "PASS" : "FAIL") \(name)")
        if !ok { failures += 1 }
    }

    func run() {
        setvbuf(stdout, nil, _IOLBF, 0) // progress shows even if the run is killed
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in
            print("dialog-test: FAIL timed out"); self?.failures += 1; self?.finish()
        }
        load(in: controller.current) { [self] in
            mainTab = controller.current
            alertStep()
        }
    }

    private func load(in tab: Tab?, then: @escaping () -> Void) {
        var done = false
        controller.onFinishLoad = { [weak self] loaded in
            guard !done, loaded === tab, loaded.liveWebView?.url == self?.page else { return }
            done = true
            self?.controller.onFinishLoad = nil
            self?.after(0.6, then) // the frame loads too
        }
        tab?.load(page)
    }

    // MARK: Steps

    private func alertStep() {
        // The page is frozen while its dialog is up: snapshot it first.
        controller.current?.liveWebView?.takeSnapshot(with: nil) { [self] image, _ in
            pageImage = image
            js("run('alert', 'Your Mac is infected!\\u202E9910-555-008\\u202C\\u200B Call now')")
            after(0.6) { [self] in alertShown() }
        }
    }

    private func alertShown() {
        do {
            let sheet = dialogSheet()
            let texts = Self.labels(in: sheet)
            check(sheet != nil, "alert shows a sheet on the tab")
            check(texts.contains("127.0.0.1 says"), "title is written by the browser from the origin (\(texts.first ?? "-"))")
            check(sheet != nil && texts.contains { $0.contains("Call now") }
                  && !texts.joined().unicodeScalars.contains { $0.value == 0x202E || $0.value == 0x200B }, "bidi override and zero-width chars removed")
            check(sheet != nil && suppression(in: sheet) == nil, "first dialog has no \u{201C}Don\u{2019}t allow more\u{201D} checkbox")
            // Offscreen captures paint dark sheets white: check the appearance directly.
            let wantDark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            check(sheet != nil && (sheet?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua) == wantDark,
                  "dialog follows the \(wantDark ? "dark" : "light") appearance")
            let shot = output.deletingPathExtension().appendingPathExtension("alert.png")
            SelfTest.writeWindowPNG(of: controller, to: shot, webImage: pageImage) { [self] _ in
                end(sheet, .alertFirstButtonReturn)
                expectLast(["alert", "undefined"], "alert returns to the page after OK") { [self] in confirmStep() }
            }
        }
    }

    private func confirmStep() {
        js("run('confirm', 'Delete everything?')")
        after(0.6) { [self] in
            let sheet = dialogSheet()
            let buttons = DownloadTest.buttons(in: sheet?.contentView)
            let ok = buttons.first { $0.title == "OK" }, cancel = buttons.first { $0.title == "Cancel" }
            check(ok?.keyEquivalent == "\r" && cancel?.keyEquivalent == "\u{1b}", "confirm: Return = OK, Escape = Cancel (\(buttons.map { "\($0.title)=\($0.keyEquivalent.unicodeScalars.map { $0.value })" }))")
            check(suppression(in: sheet).map { !$0.isHidden } == true, "second dialog offers \u{201C}Don\u{2019}t allow more dialogs\u{201D}")
            end(sheet, .alertSecondButtonReturn)
            expectLast(["confirm", "false"], "Cancel answers false") { [self] in promptStep() }
        }
    }

    private func promptStep() {
        js("run('prompt', 'Your name?', 'x'.repeat(5000))")
        after(0.6) { [self] in
            let sheet = dialogSheet()
            let field = Self.fields(in: sheet?.contentView).first { $0.isEditable }
            check(field?.stringValue.count == 1000, "prompt default capped at 1000 chars (\(field?.stringValue.count ?? -1))")
            check(sheet?.firstResponder === field?.currentEditor() || sheet?.firstResponder === field, "prompt field has focus")
            field?.stringValue = "Ada"
            end(sheet, .alertFirstButtonReturn)
            expectLast(["prompt", "Ada"], "prompt returns what was typed") { [self] in backgroundStep() }
        }
    }

    /// A tab in the background can't show a dialog over the one in front.
    private func backgroundStep() {
        guard let main = mainTab else { return finish() }
        controller.newTab(nil)
        main.liveWebView?.evaluateJavaScript("run('confirm', 'From the background')")
        after(0.6) { [self] in
            check(controller.window?.attachedSheet == nil, "background tab's dialog is not shown")
            controller.closeTab(nil) // back to the main tab
            expectLast(["confirm", "false"], "and the page gets the cancelled answer") { [self] in throttleStep() }
        }
    }

    /// `for (;;) confirm()` in a background tab: each answer waits longer,
    /// so the loop can't flood the browser's main thread, and closing the
    /// tab answers what is still waiting.
    private func throttleStep() {
        guard mainTab != nil else { return finish() }
        let loop = controller.makeTab(selecting: false)
        var started = false
        controller.onFinishLoad = { [self] loaded in
            guard !started, loaded === loop, loaded.liveWebView?.url == page else { return }
            started = true
            self.controller.onFinishLoad = nil
            loop.liveWebView?.evaluateJavaScript("setTimeout(() => { for (;;) confirm('You won! Call now'); }, 0)")
            let t0 = ProcessInfo.processInfo.systemUptime
            after(2.0) { [self] in
                let n = loop.suppressedDialogCount
                let dt = ProcessInfo.processInfo.systemUptime - t0
                print("dialog-test: endless confirm() loop in a background tab: \(n) round trips in \(String(format: "%.1f", dt)) s")
                check(n > 0 && n < 20, "a background dialog loop is paced (\(n) answers in 2 s)")
                check(loop.pendingSuppressedCount == 1, "one answer is waiting")
                // A load in the tab (address bar, HTTPS-only Continue, revoke…)
                // sends the waiting answer first, so WebKit doesn't hold it.
                var other = URLComponents(url: page, resolvingAgainstBaseURL: false)!; other.host = "localhost"; other.path = "/frame.html"
                loop.load(other.url!) // another site: a new process, as when the user leaves a hung page
                check(loop.pendingSuppressedCount == 0, "a new load answers what was waiting")
                after(0.8) { [self] in
                    // Observed in WebKit, with or without pacing: a page that
                    // never yields can't be navigated away from. Pacing must
                    // hold meanwhile (no spinning while the load waits).
                    print("dialog-test: load away from the loop committed: \(loop.committedURL?.host == "localhost")")
                    let left = loop.suppressedDialogCount
                    after(1.0) { [self] in
                        let more = loop.suppressedDialogCount - left
                        check(more < 5, "still paced while the load waits (\(more) answers in 1 s)")
                        controller.close(loop, remember: false)
                        loopClose()
                    }
                }
            }
        }
        loop.load(page)
    }

    /// Closing a tab answers what is waiting.
    private func loopClose() {
        // The same site as the loop closed above: its process was ended on
        // close, so this tab's script runs (before, the closed page kept
        // spinning in a process WebKit could hand to this tab).
        let otherPage = page
        let loop = controller.makeTab(selecting: false)
        var started = false
        controller.onFinishLoad = { [self] loaded in
            guard !started, loaded === loop, loaded.liveWebView?.url == otherPage else { return }
            started = true
            controller.onFinishLoad = nil
            loop.liveWebView?.evaluateJavaScript("setTimeout(() => { for (;;) confirm('again'); }, 0)")
            after(1.0) { [self] in
                check(loop.pendingSuppressedCount == 1, "a second loop: one answer waiting")
                let pid = Tab.processID(of: loop.liveWebView) ?? 0
                check(pid > 0 && kill(pid, 0) == 0, "the looping page's process is alive before the close")
                controller.close(loop, remember: false)
                check(loop.pendingSuppressedCount == 0, "closing the tab answers what was waiting")
                after(0.5) { [self] in
                    check(pid > 0 && kill(pid, 0) != 0, "and ends the looping page's process (pid \(pid))")
                    frameStep()
                }
            }
        }
        loop.load(otherPage)
    }

    private func frameStep() {
        js("askFrame('Enter your bank password on the next page')")
        after(0.8) { [self] in
            let sheet = dialogSheet()
            let texts = Self.labels(in: sheet)
            check(texts.contains("An embedded page on localhost says"), "cross-origin frame is named as embedded (\(texts.first ?? "-"))")
            end(sheet, .alertFirstButtonReturn)
            expectLast(["frame", "true"], "frame gets OK") { [self] in fileStep() }
        }
    }

    private func fileStep() {
        js("document.getElementById('many').click()")
        after(1.0) { [self] in
            let panel = controller.window?.attachedSheet as? NSOpenPanel
            check(panel != nil, "file input opens the system open panel as a sheet")
            check(panel?.allowsMultipleSelection == true && panel?.canChooseFiles == true, "multiple attribute → multiple selection")
            check(panel?.message == "Choose files to share with 127.0.0.1", "panel names the site (\(panel?.message ?? "-"))")
            SelfTest.writeWindowPNG(of: controller, to: output) { [self] error in
                check(error == nil, "screenshot \(output.lastPathComponent)")
                let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zs-dialog-test-\(getpid())")
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let files = ["a.txt", "b.txt"].map { dir.appendingPathComponent($0) }
                files.forEach { try? Data("zerosoft".utf8).write(to: $0) }
                controller.answerFileChooserForTest(files)
                expectLast(["files", "many", "a.txt,b.txt"], "chosen files reach the page") { [self] in
                    files.forEach { try? FileManager.default.removeItem(at: $0) }
                    try? FileManager.default.removeItem(at: dir)
                    singleFileCancel()
                }
            }
        }
    }

    private func singleFileCancel() {
        js("document.getElementById('one').click()")
        after(1.0) { [self] in
            let panel = controller.window?.attachedSheet as? NSOpenPanel
            check(panel != nil && panel?.allowsMultipleSelection == false, "single file input → single selection")
            check(panel != nil && AppDelegate.controllerUnderPageDialog(panel) == nil, "the open panel keeps its own \u{2318}1\u{2026}4 and \u{2318}W")
            controller.dismissPageDialog()
            after(0.5) { [self] in
                log { [self] entries in
                    check(!entries.contains { $0.count > 1 && $0[0] == "files" && $0[1] == "one" },
                          "cancelled chooser sends no file")
                    check(entries.last == ["cancel", "one"], "the page hears the cancel (handler called; got \(entries.last ?? []))")
                    folderStep()
                }
            }
        }
    }

    /// <input webkitdirectory>: a folder is only sent after "Upload N files?".
    private func folderStep() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zs-dir-\(getpid())")
        try? FileManager.default.createDirectory(at: dir.appendingPathComponent("sub"), withIntermediateDirectories: true)
        for p in ["a.txt", "sub/b.txt"] { try? Data("zerosoft".utf8).write(to: dir.appendingPathComponent(p)) }
        let cleanup = { try? FileManager.default.removeItem(at: dir) }
        js("document.getElementById('dir').click()")
        after(1.0) { [self] in
            let panel = controller.window?.attachedSheet as? NSOpenPanel
            check(panel?.canChooseDirectories == true && panel?.canChooseFiles == false, "webkitdirectory → folder chooser")
            check(panel?.message == "Choose a folder to share with 127.0.0.1", "folder chooser names the site (\(panel?.message ?? "-"))")
            controller.answerFileChooserForTest([dir])
            after(0.8) { [self] in
                let sheet = dialogSheet()
                let texts = Self.labels(in: sheet)
                check(texts.contains("Upload 2 files to 127.0.0.1?"), "asks before sending a folder (\(texts.first ?? "-"))")
                let buttons = DownloadTest.buttons(in: sheet?.contentView)
                check(buttons.first { $0.title == "Cancel" }?.keyEquivalent == "\r" && buttons.first { $0.title == "Upload" }?.keyEquivalent == "",
                      "Return means Cancel; Upload has no key")
                log { [self] before in
                    check(!before.contains { $0.count > 1 && $0[1] == "dir" }, "nothing sent before the answer")
                    end(sheet, .alertSecondButtonReturn)
                    expectLast(["files", "dir", "\(dir.lastPathComponent)/a.txt,\(dir.lastPathComponent)/sub/b.txt"],
                               "after Upload the page gets the folder's files") { [self] in
                        cleanup()
                        closeWhileOpen()
                    }
                }
            }
        }
    }

    /// Closing a tab with its dialog up ends the dialog (WebKit's handler is
    /// called; nothing is left on screen).
    private func closeWhileOpen() {
        controller.newTab(nil)
        let extra = controller.current
        load(in: extra) { [self] in
            // The page leaves for another site and asks for a password while
            // the new page loads: the old page's prompt must not stay over it.
            extra?.liveWebView?.evaluateJavaScript(
                "setTimeout(() => { location.href = 'http://localhost:' + location.port + '/frame.html'; prompt('Session expired. Password?') }, 0)")
            after(0.3) { [self] in
                let early = dialogSheet() != nil
                after(1.5) { [self] in
                    let still = dialogSheet()
                    print("dialog-test: prompt up early=\(early) after 1.5 s=\(still != nil), committed=\(extra?.committedURL?.host ?? "-")")
                    // WebKit holds a navigation while the old page waits on its
                    // prompt (it must run beforeunload there first), so the prompt
                    // can't end up over the next site and the bar can't show it.
                    // (The dismiss on navigation start/commit is a second layer.)
                    check(still != nil && extra?.committedURL?.host == "127.0.0.1" && controller.addressBarText.contains("127.0.0.1"),
                          "while its prompt is up, the page and the bar stay on the asking site (\(controller.addressBarText))")
                    end(still, .alertSecondButtonReturn) // the user answers
                    after(1.5) { [self] in
                    check(dialogSheet() == nil && extra?.committedURL?.host == "localhost",
                          "after the answer the page leaves, no dialog left over (now on \(extra?.committedURL?.host ?? "-"))")
                    extra?.liveWebView?.evaluateJavaScript("setTimeout(() => alert('about to close'), 0)")
                    after(0.6) { [self] in
                        check(dialogSheet() != nil, "dialog up in the second tab")
                        pressCommandW()
                        after(0.5) { [self] in
                            check(controller.window?.attachedSheet == nil && controller.pageDialog == nil && controller.current === mainTab
                                  && controller.tabs.count == 1, "\u{2318}W under a dialog closes the tab and its dialog")
                            blockStep()
                        }
                    }
                    }
                }
            }
        }
    }

    private func key(_ chars: String, _ code: UInt16) -> NSEvent? {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime,
                         windowNumber: controller.window?.attachedSheet?.windowNumber ?? 0, context: nil,
                         characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)
    }

    /// ⌘W while the dialog sheet is the key window, through the app's key
    /// monitor (or, with no key window in this session, the same routing
    /// and handler it uses).
    private func pressCommandW() {
        let sheet = controller.window?.attachedSheet
        check(AppDelegate.controllerUnderPageDialog(sheet) === controller, "keys under a page dialog are routed to its window")
        // ⌘Z on AZERTY is the QWERTY W key: it must not close the tab.
        if let z = key("z", 13) {
            check(!AppDelegate.handleKeyUnderPageDialog(z, in: controller) && controller.tabs.count == 2, "\u{2318}Z on AZERTY doesn't close the tab")
        }
        guard let e = key("w", 13) else { return }
        if NSApp.keyWindow != nil, NSApp.keyWindow === sheet {
            NSApp.postEvent(e, atStart: false)
        } else {
            print("dialog-test: no key window in this session, calling the monitor's handler directly")
            _ = AppDelegate.handleKeyUnderPageDialog(e, in: controller)
        }
    }

    private func blockStep() {
        js("run('alert', 'A'.repeat(10000))")
        after(0.6) { [self] in
            let sheet = dialogSheet()
            let longest = Self.labels(in: sheet).map(\.count).max() ?? 0
            check(sheet != nil && longest > 1000 && longest <= 1501, "long message capped (\(longest) chars)")
            suppression(in: sheet)?.state = .on
            end(sheet, .alertFirstButtonReturn)
            after(0.3) { [self] in
                js("run('confirm', 'Again?')")
                after(0.6) { [self] in
                    check(controller.window?.attachedSheet == nil, "after the checkbox, no more dialogs")
                    expectLast(["confirm", "false"], "silenced confirm answers false") { [self] in reloadStep() }
                }
            }
        }
    }

    private func reloadStep() {
        var done = false
        controller.onFinishLoad = { [weak self] _ in
            guard let self, !done else { return }
            done = true
            self.controller.onFinishLoad = nil
            self.after(0.5) {
                self.js("run('alert', 'I am back after a reload')")
                self.after(0.6) {
                    self.check(self.controller.window?.attachedSheet == nil, "a reload doesn't bring dialogs back")
                    self.expectLast(["alert", "undefined"], "the reloaded page ran and got its answer") { self.finish() }
                }
            }
        }
        mainTab?.liveWebView?.reload()
    }

    private func finish() {
        print("dialog-test: \(failures == 0 ? "ALL PASS" : "\(failures) FAILED")")
        let code: Int32 = failures == 0 ? 0 : 1
        DispatchQueue.main.async { exit(code) }
    }

    // MARK: Helpers

    private func js(_ s: String) { controller.current?.liveWebView?.evaluateJavaScript(s) }

    private func dialogSheet() -> NSWindow? {
        guard let sheet = controller.window?.attachedSheet, controller.pageDialog?.sheet === sheet else { return nil }
        return sheet
    }

    private func end(_ sheet: NSWindow?, _ code: NSApplication.ModalResponse) {
        guard let sheet else { return }
        controller.window?.endSheet(sheet, returnCode: code)
    }

    private func suppression(in sheet: NSWindow?) -> NSButton? {
        DownloadTest.buttons(in: sheet?.contentView).first { $0.title.hasPrefix("Don\u{2019}t allow more") && !$0.isHidden }
    }

    private func log(_ then: @escaping ([[String]]) -> Void) {
        mainTab?.liveWebView?.evaluateJavaScript("JSON.stringify(log.map(e => e.map(String)))") { result, _ in
            let data = Data(((result as? String) ?? "[]").utf8)
            then((try? JSONSerialization.jsonObject(with: data)) as? [[String]] ?? [])
        }
    }

    private func expectLast(_ want: [String], _ name: String, then: @escaping () -> Void) {
        after(0.4) { [self] in
            log { [self] entries in
                let last = entries.last ?? []
                check(last == want,
                      "\(name) (got \(last))")
                then()
            }
        }
    }

    private func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }

    static func fields(in view: NSView?) -> [NSTextField] {
        guard let view else { return [] }
        return (view as? NSTextField).map { [$0] } ?? view.subviews.flatMap { fields(in: $0) }
    }

    static func labels(in sheet: NSWindow?) -> [String] {
        fields(in: sheet?.contentView).filter { !$0.isEditable && !$0.isHidden }.map(\.stringValue).filter { !$0.isEmpty }
    }
}
