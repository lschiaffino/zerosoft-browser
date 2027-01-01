import AppKit
import BrowserCore
import WebKit

/// `ZeroBrowser --fullscreen-test out.png http://127.0.0.1:PORT/index.html`
/// (serve Tests/FullscreenPages). A video player's full screen button works
/// (the Fullscreen API is on); a page can't go full screen without a click;
/// full screen shows a notice naming the site and how to leave, that fades;
/// Esc leaves even though the page swallows it; ⌘C stays in full screen;
/// ⌘T, ⌃Tab and ⌘W leave first and then do what they say; a page's alert()
/// leaves first and shows on the browser window; a page that hangs in full
/// screen loses its window within 2 s and is whole once it answers;
/// WebKit's window never outlives its tab. Writes out-notice.png (the page
/// with the notice) and out-notice-again.png (brought back from the edge).
/// Prints PASS/FAIL per check, exits 0 only if all pass.
final class FullscreenTest {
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
        print("fullscreen-test: \(ok ? "PASS" : "FAIL") \(name)")
        if !ok { failures += 1 }
    }

    private var wv: WKWebView? { controller.current?.liveWebView }
    private var state: WKWebView.FullscreenState { wv?.fullscreenState ?? .notInFullscreen }
    private var fullscreenWindows: [NSWindow] {
        NSApp.windows.filter { $0.isVisible && NSStringFromClass(type(of: $0)).contains("FullScreen") }
    }

    func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        DispatchQueue.main.asyncAfter(deadline: .now() + 180) { [weak self] in
            print("fullscreen-test: FAIL timed out"); self?.failures += 1; self?.finish()
        }
        waitLoad { [self] in start() }
        controller.open(page, typed: true)
    }

    private func js(_ code: String, _ then: @escaping (String) -> Void) {
        wv?.evaluateJavaScript(code) { v, _ in then(v as? String ?? "\(v ?? "nil")") }
    }

    /// As a click on the player's button: WebKit counts script the browser runs as a user gesture.
    private func enter(_ then: @escaping (Bool) -> Void) {
        wv?.callAsyncJavaScript("await player.requestFullscreen(); return 'ok'", arguments: [:], in: nil, in: .page) { [self] r in
            waitState(.inFullscreen) { ok in then(ok && (try? r.get()) != nil) }
        }
    }

    private func waitState(_ want: WKWebView.FullscreenState, tries: Int = 40, _ then: @escaping (Bool) -> Void) {
        if state == want { return after(0.3) { then(true) } }
        if tries == 0 { return then(false) }
        after(0.1) { [self] in waitState(want, tries: tries - 1, then) }
    }

    private func key(_ chars: String, _ code: UInt16, _ mods: NSEvent.ModifierFlags) {
        guard let window = NSApp.keyWindow ?? wv?.window,
              let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: ProcessInfo.processInfo.systemUptime,
                                       windowNumber: window.windowNumber, context: nil, characters: chars,
                                       charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code) else { return }
        NSApp.sendEvent(e)
    }

    private func start() {
        guard let wv, let browserWindow = controller.window else { check(false, "page loaded"); return finish() }
        js("JSON.stringify([document.fullscreenEnabled, log])") { [self] v in
            check(v.hasPrefix("[true,"), "the page may ask for full screen (document.fullscreenEnabled, got \(v))")
            check(v.contains("unprompted:refused"), "a page can't go full screen by itself, without a click")
            check(state == .notInFullscreen && fullscreenWindows.isEmpty, "and nothing went full screen")
            enter { [self] ok in
                check(ok, "the player's full screen button works")
                check(wv.window !== browserWindow && wv.window != nil, "the page is in its own full-screen window")
                check(fullscreenWindows.count >= 1, "control: WebKit's full-screen window is found on screen")
                js("document.fullscreenElement && document.fullscreenElement.id") { [self] id in
                    check(id == "player", "the player is the full-screen element (got \(id))")
                    let n = controller.fullscreenNotice
                    check(n.shownText?.title == "127.0.0.1 is full screen", "the notice names the site (got \(n.shownText?.title ?? "none"))")
                    check(n.shownText?.detail == "Press Esc to exit full screen", "the notice says how to leave")
                    let p = n.panelForTest
                    check(p?.isVisible == true && p?.parent === wv.window, "the notice is over the full-screen window")
                    check(p?.ignoresMouseEvents == true, "clicks go through the notice to the page")
                    if let p, let fs = wv.window, let pf = Optional(p.frame) {
                        check(fs.frame.contains(pf) && pf.maxY > fs.frame.midY, "the notice is at the top of the screen")
                    }
                    shotNotice { [self] in
                        after(PageFullscreen.noticeSeconds + 0.8) { [self] in
                            check(controller.fullscreenNotice.shownText == nil, "the notice fades after \(Int(PageFullscreen.noticeSeconds)) s")
                            check(state == .inFullscreen, "and the page stays full screen")
                            edge()
                        }
                    }
                }
            }
        }
    }

    /// The mouse (a stand-in position) reaching the top edge brings the
    /// notice back; resting there doesn't flash it again; leaving and coming
    /// back does.
    private func edge() {
        guard let fs = wv?.window else { check(false, "full-screen window"); return escape() }
        let n = controller.fullscreenNotice
        // The screen's own frame (not the window's the code also reads), so a wrong edge shows.
        let scr = fs.screen?.frame ?? fs.frame
        let top = scr.maxY
        n.mouseLocation = { NSPoint(x: scr.midX, y: top - 300) }
        check(n.isWatchingEdge, "the top edge is watched while the page is full screen")
        after(0.6) { [self] in
            check(n.shownText == nil && n.timesShown == 1, "the mouse in the page doesn't bring the notice back")
            n.mouseLocation = { NSPoint(x: scr.minX - 200, y: top) }
        }
        after(1.2) { [self] in
            check(n.shownText == nil && n.timesShown == 1, "nor does the same height beside the screen (another screen's menu bar)")
            n.mouseLocation = { NSPoint(x: scr.midX, y: top - 1) }
            after(0.6) { [self] in
                check(n.shownText?.title == "127.0.0.1 is full screen" && n.timesShown == 2, "the mouse at the top edge brings it back (shown \(n.timesShown)×)")
                shotNotice("-notice-again") {}
                after(PageFullscreen.noticeSeconds + 1.6) { [self] in
                    check(n.shownText == nil && n.timesShown == 2, "resting at the edge: it fades and stays away")
                    n.mouseLocation = { NSPoint(x: scr.midX, y: top - 300) }
                    after(0.6) { [self] in
                        n.mouseLocation = { NSPoint(x: scr.midX, y: top) }
                        after(0.6) { [self] in
                            check(n.timesShown == 3, "leaving the edge and coming back shows it again")
                            n.mouseLocation = { NSEvent.mouseLocation }
                            escape()
                        }
                    }
                }
            }
        }
    }

    private func escape() {
        js("trySelfExitKeys = []; 'ok'") { [self] _ in
            key("\u{1b}", 53, [])
            waitState(.notInFullscreen) { [self] ok in
                check(ok, "Esc leaves full screen, though the page swallows Esc")
                check(wv?.window === controller.window, "the page is back in the browser window")
                check(fullscreenWindows.isEmpty, "no full-screen window is left")
                check(controller.fullscreenNotice.shownText == nil, "no notice is left")
                check(!controller.fullscreenNotice.isWatchingEdge, "and the top edge isn't watched any more")
                let before = controller.fullscreenNotice.timesShown
                controller.fullscreenNotice.mouseLocation = { [self] in NSPoint(x: 0, y: controller.window?.screen?.frame.maxY ?? 0) }
                after(0.6) { [self] in
                    check(controller.fullscreenNotice.timesShown == before && controller.fullscreenNotice.shownText == nil,
                          "out of full screen, the top edge shows nothing")
                    controller.fullscreenNotice.mouseLocation = { NSEvent.mouseLocation }
                    js("JSON.stringify(trySelfExitKeys)") { [self] v in
                        check(!v.contains("Escape"), "the Esc that leaves never reaches the page, which can't cancel it (saw \(v))")
                        copyStays()
                    }
                }
            }
        }
    }

    private func copyStays() {
        let pb = NSPasteboard.general
        let saved = pb.string(forType: .string)
        enter { [self] ok in
            check(ok, "full screen again")
            js("getSelection().selectAllChildren(document.getElementById('player')); 'ok'") { [self] _ in
                pb.clearContents()
                key("c", 8, .command)
                after(0.8) { [self] in
                    check(state == .inFullscreen, "⌘C stays in full screen")
                    check(pb.string(forType: .string)?.contains("Player") == true, "and copies the page's selection (got \(pb.string(forType: .string) ?? "nothing"))")
                    pb.clearContents()
                    if let saved { pb.setString(saved, forType: .string) }
                    newTabLeaves()
                }
            }
        }
    }

    private func newTabLeaves() {
        let first = controller.current
        let count = controller.tabs.count
        key("t", 17, .command)
        waitFor({ [self] in controller.tabs.count == count + 1 }) { [self] ok in
            check(ok, "⌘T in full screen opens a new tab")
            check(first?.liveWebView?.fullscreenState == .notInFullscreen, "after leaving full screen")
            check(!NSStringFromClass(type(of: first?.liveWebView?.window ?? NSWindow())).contains("FullScreen"),
                  "and the page isn't left in WebKit's window")
            check(controller.current !== first, "the new tab is in front")
            check(fullscreenWindows.isEmpty, "no full-screen window is left")
            guard let first else { return finish() }
            controller.select(first)
            after(0.5) { [self] in
                check(first.liveWebView?.superview === controller.webContainer, "back in front, the page is in the browser window")
                ctrlTabLeaves(first)
            }
        }
    }

    private func ctrlTabLeaves(_ first: Tab) {
        enter { [self] ok in
            check(ok, "full screen again")
            key("\t", 48, .control)
            waitFor({ [self] in controller.current !== first }) { [self] ok in
                check(ok, "⌃Tab in full screen switches tabs")
                check(first.liveWebView?.fullscreenState == .notInFullscreen, "after leaving full screen")
                check(fullscreenWindows.isEmpty, "no full-screen window is left")
                controller.select(first)
                after(0.5) { [self] in alertLeaves(first) }
            }
        }
    }

    private func alertLeaves(_ first: Tab) {
        enter { [self] ok in
            check(ok, "full screen again")
            // Run by the page a moment later, as its own script would.
            js("setTimeout(() => { alert('hello from the page'); log.push('alert:done') }, 100); 'ok'") { _ in }
            let shownAt = Date()
            waitFor({ [self] in controller.pageDialog != nil }) { [self] ok in
                check(ok, "a page's alert() in full screen is shown")
                check(Date().timeIntervalSince(shownAt) < 1.5, "without waiting for WebKit's 2 s fallback")
                check(fullscreenWindows.isEmpty, "after full screen is off screen")
                check(controller.pageDialog?.sheet.sheetParent === controller.window, "on the browser window, under its address bar")
                controller.dismissPageDialog()
                waitState(.notInFullscreen) { [self] ok in
                    check(ok, "answered, the page leaves full screen")
                    after(0.3) { [self] in
                    check(wv?.window === controller.window && wv?.superview === controller.webContainer, "and is back in the browser window")
                    js("JSON.stringify(log)") { [self] v in
                        check(v.contains("alert:done"), "the page runs again after its alert")
                        cameraLeaves(first)
                    }
                    }
                }
            }
        }
    }

    /// A question sheet is up on the browser window, out of full screen.
    private func questionOnBrowserWindow(_ what: String) {
        check(state == .notInFullscreen, "\(what): full screen ended first")
        check(fullscreenWindows.isEmpty, "\(what): no full-screen window hides it")
        check(controller.window?.attachedSheet != nil && controller.window?.attachedSheet?.sheetParent === controller.window,
              "\(what): the question is a sheet on the browser window, under its address bar")
    }

    /// getUserMedia from a full-screen page: full screen ends, then the
    /// camera question (it used to go up hidden behind WebKit's window). While
    /// it is up, the page can't go full screen over it.
    private func cameraLeaves(_ first: Tab) {
        MediaTestHooks.neverGrant = true // never a real camera or a macOS prompt
        MediaTestHooks.assumeActive = true
        enter { [self] ok in
            check(ok, "full screen again")
            // What WebKit calls for getUserMedia (this Mac has no camera, so
            // WebKit itself would answer OverconstrainedError without asking).
            var answer = "pending", answers = 0
            if let wv { controller.handleMediaRequest(in: wv, scheme: "http", host: page.host ?? "", port: page.port ?? 80, kind: .camera) { d in
                answer = d == .grant ? "granted" : "denied"; answers += 1
            } }
            waitFor({ [self] in controller.pageDialog != nil && state == .notInFullscreen }) { [self] ok in
                check(ok, "camera request in full screen: the question is shown")
                questionOnBrowserWindow("camera")
                let text = controller.pageDialog.map { Self.texts(in: $0.sheet.contentView ?? NSView()) } ?? ""
                check(text.lowercased().contains("camera"), "it is the camera question")
                SelfTest.writeWindowPNG(of: controller, to: URL(fileURLWithPath: output.deletingPathExtension().path + "-camera.png")) { _ in }
                // A click the page could still get (PiP's exit hands it one): it asks for full screen again.
                wv?.callAsyncJavaScript("await player.requestFullscreen().catch(() => {}); return 'ok'", arguments: [:], in: nil, in: .page) { _ in }
                after(2.0) { [self] in
                    check(state == .notInFullscreen && fullscreenWindows.isEmpty, "the page can't go full screen over the question")
                    check(controller.pageDialog != nil, "and the question is still up")
                    controller.dismissPageDialog()
                    after(0.6) { [self] in
                        check(answer == "denied" && answers == 1, "dismissed: the page is refused, once (got \(answer), \(answers)×)")
                        rememberedStays(first)
                    }
                }
            }
        }
    }

    /// A camera already allowed for the site: no question, so full screen
    /// stays (a video call asking again must not throw you out).
    private func rememberedStays(_ first: Tab) {
        let site = MediaSite.key(scheme: "http", host: page.host ?? "", port: page.port ?? 80)
        controller.exceptions.media.allow(frame: site, top: MediaSite.key(first.committedURL), kind: .camera)
        var label = ""
        MediaTestHooks.onDecision = { l, _, _ in label = l }
        enter { [self] ok in
            check(ok, "full screen again")
            if let wv { controller.handleMediaRequest(in: wv, scheme: "http", host: page.host ?? "", port: page.port ?? 80, kind: .camera) { _ in } }
            after(1.5) { [self] in
                check(label == "grant:remembered", "an allowed camera is answered without a question (got \(label))")
                check(state == .inFullscreen && controller.pageDialog == nil, "and the page stays full screen")
                MediaTestHooks.onDecision = nil
                controller.exceptions.media.revoke(onTop: MediaSite.key(first.committedURL))
                key("\u{1b}", 53, [])
                waitState(.notInFullscreen) { [self] _ in fileLeaves(first) }
            }
        }
    }

    /// <input type=file> in full screen used to be refused silently; now
    /// full screen ends and the file chooser opens, naming the site.
    private func fileLeaves(_ first: Tab) {
        enter { [self] ok in
            check(ok, "full screen again")
            wv?.callAsyncJavaScript("document.getElementById('file').click(); return 'ok'", arguments: [:], in: nil, in: .page) { _ in }
            waitFor({ [self] in controller.pageDialog?.sheet is NSOpenPanel }) { [self] ok in
                check(ok, "file chooser in full screen: it opens")
                questionOnBrowserWindow("file chooser")
                controller.answerFileChooserForTest([])
                after(0.6) { [self] in
                    check(controller.pageDialog == nil && controller.window?.attachedSheet == nil, "answered, the chooser goes")
                    printLeaves(first)
                }
            }
        }
    }

    /// window.print() in full screen: the print sheet goes up on the browser
    /// window once full screen is off screen (the page waits inside print()).
    private func printLeaves(_ first: Tab) {
        enter { [self] ok in
            check(ok, "full screen again")
            js("setTimeout(() => { print(); log.push('print:done') }, 100); 'ok'") { _ in }
            waitFor({ [self] in !controller.pagePrintsWaiting.isEmpty }) { [self] ok in
                check(ok, "print() in full screen: the print sheet is shown")
                check(fullscreenWindows.isEmpty, "print: no full-screen window hides it")
                check(controller.window?.attachedSheet?.sheetParent === controller.window, "print: the sheet is on the browser window")
                if let sheet = controller.window?.attachedSheet { controller.window?.endSheet(sheet, returnCode: .cancel) }
                waitState(.notInFullscreen) { [self] ok in
                    check(ok, "cancelled, the page leaves full screen")
                    after(0.4) { [self] in
                        check(wv?.superview === controller.webContainer, "and is back in the browser window")
                        js("JSON.stringify(log)") { [self] v in
                            check(v.contains("print:done"), "print() returned")
                            downloadLeaves(first)
                        }
                    }
                }
            }
        }
    }

    /// A download a full-screen page starts: full screen ends, then the
    /// download question (it used to wait, unseen, until full screen ended).
    private func downloadLeaves(_ first: Tab) {
        enter { [self] ok in
            check(ok, "full screen again")
            js("document.getElementById('dl').click(); 'ok'") { _ in }
            waitFor({ [self] in controller.window?.attachedSheet is NSPanel && state == .notInFullscreen }) { [self] ok in
                check(ok, "download in full screen: the question is shown")
                questionOnBrowserWindow("download")
                let text = (controller.window?.attachedSheet?.contentView).map { Self.texts(in: $0) } ?? ""
                check(text.contains("Allow downloads on"), "it is the download question")
                if let sheet = controller.window?.attachedSheet { controller.window?.endSheet(sheet, returnCode: .alertFirstButtonReturn) }
                after(0.6) { [self] in
                    check(controller.window?.attachedSheet == nil, "Don\u{2019}t Allow: the question goes")
                    hangLeaves(first)
                }
            }
        }
    }

    private static func texts(in view: NSView) -> String {
        ((view as? NSTextField)?.stringValue ?? "") + " " + view.subviews.map { texts(in: $0) }.joined(separator: " ")
    }

    /// The page hangs (6 s) in full screen, then ⌃Tab: WebKit can't leave
    /// without it, so after the 2 s wait the browser takes its window off
    /// screen itself and switches; when the page runs again, it is whole.
    private func hangLeaves(_ first: Tab) {
        enter { [self] ok in
            check(ok, "full screen again")
            js("setTimeout(() => { const t = Date.now(); while (Date.now() - t < 6000) {} log.push('hang:over') }, 50); 'ok'") { _ in }
            after(0.4) { [self] in
                let sent = Date()
                key("\t", 48, .control)
                waitFor({ [self] in controller.current !== first }, tries: 40) { [self] ok in
                    check(ok, "⌃Tab switches tabs while the full-screen page hangs")
                    check(Date().timeIntervalSince(sent) < 3, "within the 2 s wait")
                    check(fullscreenWindows.isEmpty, "and its full-screen window is off screen")
                    after(5) { [self] in
                        controller.select(first)
                        waitFor({ [self] in first.liveWebView?.fullscreenState == .notInFullscreen }) { [self] ok in
                            check(ok, "once the page runs again it is out of full screen")
                            check(first.liveWebView?.superview === controller.webContainer, "and shown in the browser window")
                            js("JSON.stringify(log)") { [self] v in
                                check(v.contains("hang:over"), "the page ran again")
                                closeLeaves(first)
                            }
                        }
                    }
                }
            }
        }
    }

    private func closeLeaves(_ first: Tab) {
        let count = controller.tabs.count
        enter { [self] ok in
            check(ok, "full screen again")
            key("w", 13, .command)
            waitFor({ [self] in controller.tabs.count == count - 1 }) { [self] ok in
                check(ok, "⌘W in full screen closes the tab")
                check(!controller.tabs.contains { $0 === first }, "the full-screen one")
                check(fullscreenWindows.isEmpty, "and WebKit's full-screen window went with it")
                check(controller.window?.isVisible == true, "the browser window is still there")
                finish()
            }
        }
    }

    private func waitFor(_ cond: @escaping () -> Bool, tries: Int = 50, _ then: @escaping (Bool) -> Void) {
        if cond() { return after(0.3) { then(true) } }
        if tries == 0 { return then(false) }
        after(0.1) { [self] in waitFor(cond, tries: tries - 1, then) }
    }

    /// The page as WebKit draws it full screen, with the notice where it sits.
    private func shotNotice(_ suffix: String = "-notice", _ then: @escaping () -> Void) {
        guard let wv, let fs = wv.window, let panel = controller.fullscreenNotice.panelForTest else { return then() }
        wv.takeSnapshot(with: nil) { [self] image, _ in
            defer { then() }
            guard let image else { return }
            let size = fs.frame.size
            let out = NSImage(size: size)
            out.lockFocus()
            image.draw(in: NSRect(origin: .zero, size: size))
            if let view = panel.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                panel.effectiveAppearance.performAsCurrentDrawingAppearance {
                    view.cacheDisplay(in: view.bounds, to: rep)
                }
                let pf = panel.frame
                let r = NSRect(x: pf.minX - fs.frame.minX, y: pf.minY - fs.frame.minY, width: pf.width, height: pf.height)
                NSColor(white: 0.12, alpha: 0.92).setFill()
                NSBezierPath(roundedRect: r, xRadius: 12, yRadius: 12).fill()
                rep.draw(in: r)
            }
            out.unlockFocus()
            let url = URL(fileURLWithPath: output.deletingPathExtension().path + suffix + ".png")
            if let tiff = out.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]),
               (try? png.write(to: url)) != nil {
                print("fullscreen-test: wrote \(url.path)")
            }
        }
    }

    private func finish() {
        print("fullscreen-test: \(failures == 0 ? "ALL PASS" : "\(failures) FAILED")")
        let code: Int32 = failures == 0 ? 0 : 1
        DispatchQueue.main.async { exit(code) }
    }

    private func waitLoad(_ then: @escaping () -> Void) {
        var done = false
        controller.onFinishLoad = { [weak self] _ in
            guard !done else { return }
            done = true
            self?.controller.onFinishLoad = nil
            self?.after(0.5, then)
        }
    }

    private func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }
}
