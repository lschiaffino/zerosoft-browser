import AppKit
import BrowserCore
import WebKit

/// `ZeroBrowser --media-test out.png http://127.0.0.1:PORT/index.html`
/// (serve Tests/MediaPages with `scripts/serve-test-pages.py DIR PORT`, so
/// `localhost` reaches it too: the page embeds a frame from there, another
/// site). Drives the camera/microphone question through the delegate's
/// handler with the page's and the frame's real origins, on the real tab,
/// sheet and stores. WebKit itself only forwards getUserMedia from a visible
/// page, and a headless session (no display) shows every page as hidden, so
/// the test calls the handler the delegate calls. Grants are recorded but
/// handed on as denies (`MediaTestHooks.neverGrant`): no device or macOS
/// privacy prompt is used.
final class MediaTest {
    let controller: BrowserWindowController
    let output: URL
    let page: URL
    private var failures = 0
    private var main: Tab?
    private var decisions: [(decision: String, site: String, kind: String)] = []

    init(controller: BrowserWindowController, output: URL, page: URL) {
        self.controller = controller
        self.output = output
        self.page = TestPages.fresh(page)
    }

    private var pageSite: String { MediaSite.key(page) }
    private var frameSite: String { "localhost:\(page.port ?? 80)" }

    private func check(_ ok: Bool, _ name: String) {
        print("media-test: \(ok ? "PASS" : "FAIL") \(name)")
        if !ok { failures += 1 }
    }

    func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        MediaTestHooks.neverGrant = true
        print("media-test: app active \(NSApp.isActive)")
        MediaTestHooks.onDecision = { [weak self] d, site, kind in
            print("media-test: decision \(d) \(site) \(kind)")
            self?.decisions.append((d, site, kind))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 120) { [weak self] in
            print("media-test: FAIL timed out"); self?.failures += 1; self?.finish()
        }
        main = controller.current
        load(page, in: main) { [self] in
            main?.liveWebView?.evaluateJavaScript("document.visibilityState") { [self] r, _ in
                print("media-test: page visibility \(r as? String ?? "?")")
                after(1.0) { [self] in step1() }
            }
        }
    }

    // MARK: Steps

    /// The first microphone question: title, default button, Allow disabled; refuse it.
    private func step1() {
        ask("a1", "audio")
        waitForSheet { [self] sheet in
            guard let sheet else {
                check(false, "a microphone request opens a sheet (decisions: \(decisions.map(\.decision)))")
                return finish()
            }
            let title = texts(in: sheet).first { $0.hasPrefix("Allow") } ?? ""
            check(title == "Allow \u{201C}\(pageSite)\u{201D} to use your microphone?", "sheet names the site and the device (\(title))")
            let deny = button(sheet, "Don\u{2019}t Allow"), allow = button(sheet, "Allow")
            check(deny?.keyEquivalent == "\r", "Don\u{2019}t Allow is the default (Return)")
            check(allow?.keyEquivalent == "", "Allow has no key equivalent")
            check(allow?.isEnabled == false, "Allow starts disabled (a timed click can't grant)")
            let once = button(sheet, "Allow This Time")
            check(once?.isEnabled == false && once?.keyEquivalent == "", "Allow This Time is there, disabled, with no key")
            shoot(suffix: "-sheet") { [self] in
                deny?.performClick(nil)
                result("a1") { [self] r in
                    check(r == "NotAllowedError", "Don\u{2019}t Allow: WebKit is told deny (NotAllowedError) (\(r))")
                    check(decisions.last?.decision == "deny:asked", "decision recorded as asked and refused")
                    step2()
                }
            }
        }
    }

    /// A refused device isn't asked again in this tab.
    private func step2() {
        ask("a2", "audio")
        noSheet { [self] in
            check(decisions.last?.decision == "deny:refusedBefore", "asking again: refused without a sheet (\(decisions.last?.decision ?? "-"))")
            result("a2") { [self] r in
                check(r == "NotAllowedError", "and the page gets NotAllowedError (\(r))")
                step3()
            }
        }
    }

    /// Refusing the microphone doesn't refuse the camera; Allow is enabled after the delay.
    private func step3() {
        ask("v1", "video")
        waitForSheet { [self] sheet in
            guard let sheet else { check(false, "camera request after a microphone refusal asks"); return finish() }
            let title = texts(in: sheet).first { $0.hasPrefix("Allow") } ?? ""
            check(title.hasSuffix("to use your camera?"), "camera question after a microphone refusal (\(title))")
            after(BrowserWindowController.mediaAllowDelay + 0.3) { [self] in
                let allow = button(sheet, "Allow")
                if !NSApp.isActive {
                    check(allow?.isEnabled == false, "Allow stays disabled while the browser isn't the active app")
                }
                MediaTestHooks.assumeActive = true
                after(BrowserWindowController.mediaAllowDelay + 0.3) { [self] in
                    check(allow?.isEnabled == true, "Allow is enabled once the browser has been active for the delay")
                    check(button(sheet, "Allow This Time")?.isEnabled == true, "and so is Allow This Time")
                    allow?.performClick(nil)
                    after(0.5) { [self] in step3b() }
                }
            }
        }
    }

    private func step3b() {
        check(decisions.last?.decision == "grant:asked", "Allow: granted (\(decisions.last?.decision ?? "-"))")
        ask("v2", "video")
        noSheet { [self] in
            check(decisions.last?.decision == "grant:remembered", "the camera grant is remembered, no second sheet")
            ask("b1", "both")
            noSheet { [self] in
                check(decisions.last?.decision == "deny:refusedBefore", "camera+microphone: refused (the microphone was refused) (\(decisions.last?.decision ?? "-"))")
                step4()
            }
        }
    }

    /// An embedded frame from another site: named with the page; the page's grant doesn't cover it.
    private func step4() {
        ask("f1", "video", frame: true)
        waitForSheet { [self] sheet in
            guard let sheet else { check(false, "the embedded frame's camera request asks (page grant doesn't cover it)"); return finish() }
            let title = texts(in: sheet).first { $0.hasPrefix("Allow") } ?? ""
            check(title == "Allow \u{201C}\(frameSite)\u{201D}, embedded in \u{201C}\(pageSite)\u{201D}, to use your camera?",
                  "the frame is named with the page it's on (\(title))")
            shoot(suffix: "-frame") { [self] in
                button(sheet, "Don\u{2019}t Allow")?.performClick(nil)
                result("f1") { [self] r in
                    check(r == "NotAllowedError", "frame refused: it gets NotAllowedError (\(r))")
                    check(decisions.last?.site == frameSite, "the decision is the frame's site (\(decisions.last?.site ?? "-"))")
                    // Three questions asked in this page (a1, v1, f1): no more.
                    ask("f2", "audio", frame: true)
                    noSheet { [self] in
                        check(decisions.last?.decision == "deny:tooManyQuestions", "a 4th question in the page is refused without a sheet (\(decisions.last?.decision ?? "-"))")
                        step5()
                    }
                }
            }
        }
    }

    /// Typing an address resets refusals and the count; grants stay.
    private func step5() {
        var c = URLComponents(url: page, resolvingAgainstBaseURL: false)!
        c.queryItems?.append(URLQueryItem(name: "typed", value: "1"))
        typedLoad(c.url!) { [self] in
            ask("a3", "audio")
            waitForSheet { [self] sheet in
                check(sheet != nil, "after typing an address, the microphone is asked again")
                guard sheet != nil else { return finish() }
                // Switching tabs takes the question away: refused, not remembered.
                let other = controller.addTab(html: "<title>Other</title><p>other tab</p>")
                after(0.5) { [self] in
                    check(controller.window?.attachedSheet == nil, "switching tabs closes the question")
                    check(decisions.last?.decision == "deny:dismissed", "dismissed: refused this time (\(decisions.last?.decision ?? "-"))")
                    // The page's tab is now in the background.
                    ask("bg", "audio")
                    noSheet { [self] in
                        check(decisions.last?.decision == "wait:backgroundTab", "a background tab gets no sheet: its request waits (\(decisions.last?.decision ?? "-"))")
                        controller.close(other, remember: false)
                        if let main { controller.select(main) }
                        waitForSheet { [self] sheet in
                            // The microphone again, right after a3 was dismissed.
                            check(sheet != nil, "and is asked once its tab is in front (a dismissed question isn't remembered as a refusal)")
                            if let sheet { button(sheet, "Don\u{2019}t Allow")?.performClick(nil) }
                            after(0.5) { [self] in
                                check(decisions.last?.decision == "deny:asked", "the waiting request gets the answer given (\(decisions.last?.decision ?? "-"))")
                                ask("v3", "video")
                                noSheet { [self] in
                                    check(decisions.last?.decision == "grant:remembered", "the camera grant outlives the typed address (until quit)")
                                    after(0.5) { [self] in step6() }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: In use (CaptureIndicator.swift)

    private func tabButton(_ tab: Tab?) -> NSButton? {
        guard let tab, let i = controller.tabs.firstIndex(where: { $0 === tab }) else { return nil }
        let b = controller.tabButtons
        return b.indices.contains(i) ? b[i] : nil
    }

    private func item(_ title: String) -> CaptureMenuItem? {
        controller.captureMenu().items.compactMap { $0 as? CaptureMenuItem }.first { $0.title == title }
    }

    /// The page captures camera and microphone (state injected: headless
    /// WebKit never captures): tab mark, button, menu, pause per device.
    private func step6() {
        guard let main else { return finish() }
        check(controller.captureButton.isHidden, "nothing captures: no button")
        check(tabButton(main)?.image == nil, "nothing captures: no tab mark")
        main.captureOverrideForTest = MediaCaptureStatus(camera: .active, microphone: .active)
        main.onChange?()
        after(0.3) { [self] in
            check(!controller.captureButton.isHidden, "capturing: the address-bar button shows")
            check(controller.captureButton.toolTip?.hasPrefix("Using your camera and microphone") == true,
                  "the button says what is in use (\(controller.captureButton.toolTip ?? "-"))")
            check(tabButton(main)?.image != nil, "capturing: the tab is marked")
            check(tabButton(main)?.toolTip?.contains("Using your camera and microphone") == true, "the tab's tooltip says it")
            let titles = controller.captureMenu().items.map(\.title)
            check(titles == ["Pause Camera", "Pause Microphone", "", "Stop Using Camera and Microphone",
                             "Stop and Don\u{2019}t Allow on \u{201C}\(pageSite)\u{201D}"], "the menu (\(titles))")
            shoot(suffix: "-capture") { [self] in
                guard let pause = item("Pause Camera") else { check(false, "Pause Camera item"); return finish() }
                controller.captureMenuChose(pause)
                after(0.3) { [self] in
                    check(main.captureStatus == MediaCaptureStatus(camera: .paused, microphone: .active),
                          "Pause Camera pauses only the camera")
                    check(controller.captureButton.toolTip?.hasPrefix("Using your microphone; camera paused") == true,
                          "the button says the camera is paused (\(controller.captureButton.toolTip ?? "-"))")
                    check(item("Resume Camera") != nil, "the menu offers Resume Camera")
                    step7()
                }
            }
        }
    }

    /// A background tab that captures stays marked; the button follows the current tab.
    private func step7() {
        guard let main else { return finish() }
        let other = controller.addTab(html: "<title>Other</title><p>other tab</p>")
        after(0.5) { [self] in
            check(controller.captureButton.isHidden, "another tab in front: the button hides")
            check(tabButton(main)?.image != nil, "the background tab that captures stays marked")
            shoot(suffix: "-background") { [self] in
                controller.close(other, remember: false)
                controller.select(main)
                after(0.3) { [self] in
                    guard let stop = item("Stop Using Camera and Microphone") else { check(false, "Stop item"); return finish() }
                    controller.captureMenuChose(stop)
                    after(0.3) { [self] in
                        check(!main.captureStatus.isCapturing, "Stop: nothing captures")
                        check(controller.captureButton.isHidden && tabButton(main)?.image == nil, "Stop: button and mark go away")
                        check(controller.exceptions.media.allowedDevices(onTop: pageSite).contains(.camera),
                              "Stop keeps the grant (until quit)")
                        step8()
                    }
                }
            }
        }
    }

    /// Site Info lists the grant; Stop Allowing forgets it and stops capture.
    private func step8() {
        guard let main else { return finish() }
        // The page stopped its tracks (idle) but still has the camera grant:
        // WebKit's own grant for the page must be reset too.
        main.captureOverrideForTest = .idle
        main.onChange?()
        var resets: [(Tab, CaptureState?, CaptureState?)] = []
        MediaTestHooks.onSetCapture = { resets.append(($0, $1, $2)) }
        controller.showSiteInfo(nil)
        after(0.5) { [self] in
            guard let (pop, _) = controller.siteInfoForCapture else {
                check(false, "Site Info opens on the page"); return finish()
            }
            let labels = allViews(pop).compactMap { ($0 as? NSTextField)?.stringValue }
            check(labels.contains("Camera: allowed until you quit."), "Site Info says the camera is allowed (\(labels))")
            let stopAllowing = allViews(pop).compactMap { $0 as? NSButton }.first { $0.title == "Stop Allowing Camera" }
            check(stopAllowing != nil, "Site Info offers Stop Allowing Camera")
            shoot(suffix: "-siteinfo") { [self] in
                stopAllowing?.performClick(nil)
                after(0.5) { [self] in
                    check(controller.exceptions.media.allowedDevices(onTop: pageSite).isEmpty, "Stop Allowing forgets the grant")
                    check(resets.contains { $0.0 === main && $0.1 == CaptureState.none && $0.2 == CaptureState.none },
                          "Stop Allowing stops capture in the site's tab even when idle (resets WebKit's grant)")
                    MediaTestHooks.onSetCapture = nil
                    check(controller.captureButton.isHidden, "and the button goes away")
                    check(controller.siteInfoForCapture == nil, "and Site Info closes")
                    main.captureOverrideForTest = nil
                    ask("v4", "video")
                    waitForSheet { [self] sheet in
                        check(sheet != nil, "after Stop Allowing, the camera is asked again")
                        if let sheet { button(sheet, "Don\u{2019}t Allow")?.performClick(nil) }
                        after(0.5) { [self] in finish() }
                    }
                }
            }
        }
    }

    private func finish() {
        print("media-test: \(failures == 0 ? "ALL PASS" : "\(failures) FAILED")")
        let code: Int32 = failures == 0 ? 0 : 1
        DispatchQueue.main.async { exit(code) }
    }

    // MARK: Helpers

    private var answers: [String: String] = [:]

    /// A request from the page (or, `frame`, from its embedded localhost
    /// frame), on the tab it was asked from (`main` unless given).
    private func ask(_ id: String, _ kind: String, frame: Bool = false) {
        guard let wv = main?.liveWebView else { return }
        let k: MediaRequestKind = kind == "audio" ? .microphone : kind == "video" ? .camera : .cameraAndMicrophone
        answers[id] = "pending"
        controller.handleMediaRequest(in: wv, scheme: "http", host: frame ? "localhost" : (page.host ?? ""),
                                      port: page.port ?? 80, kind: k) { [weak self] d in
            // What WebKit then does: a deny rejects getUserMedia with NotAllowedError.
            self?.answers[id] = d == .grant ? "granted" : "NotAllowedError"
        }
    }

    /// The answer handed to WebKit for `id`, once there is one (5 s max).
    private func result(_ id: String, tries: Int = 25, then: @escaping (String) -> Void) {
        let s = answers[id] ?? "none"
        if s == "pending", tries > 0 { after(0.2) { [self] in result(id, tries: tries - 1, then: then) } } else { then(s) }
    }

    private func waitForSheet(tries: Int = 25, then: @escaping (NSWindow?) -> Void) {
        if let s = controller.window?.attachedSheet { return after(0.2) { then(s) } }
        guard tries > 0 else { return then(nil) }
        after(0.2) { [self] in waitForSheet(tries: tries - 1, then: then) }
    }

    /// Waits a moment and checks no sheet came up.
    private func noSheet(then: @escaping () -> Void) {
        after(1.0) { [self] in
            check(controller.window?.attachedSheet == nil, "no sheet")
            then()
        }
    }

    private func allViews(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(allViews) }

    private func texts(in sheet: NSWindow) -> [String] {
        guard let root = sheet.contentView else { return [] }
        return allViews(root).compactMap { ($0 as? NSTextField)?.stringValue }
    }

    private func button(_ sheet: NSWindow, _ title: String) -> NSButton? {
        guard let root = sheet.contentView else { return nil }
        return allViews(root).compactMap { $0 as? NSButton }.first { $0.title == title }
    }

    private func shoot(suffix: String, then: @escaping () -> Void) {
        let base = output.deletingPathExtension().path
        let url = URL(fileURLWithPath: base + suffix + ".png")
        SelfTest.writeWindowPNG(of: controller, to: url) { error in
            if let error { print("media-test: screenshot failed \(error)") } else { print("media-test: wrote \(url.path)") }
            then()
        }
    }

    private func load(_ url: URL, in tab: Tab?, then: @escaping () -> Void) {
        guard let tab else { return finish() }
        var done = false
        controller.onFinishLoad = { [weak self] loaded in
            guard !done, loaded === tab else { return }
            done = true
            self?.controller.onFinishLoad = nil
            self?.after(0.3, then)
        }
        tab.load(url)
    }

    private func typedLoad(_ url: URL, then: @escaping () -> Void) {
        guard let tab = main else { return finish() }
        var done = false
        controller.onFinishLoad = { [weak self] loaded in
            guard !done, loaded === tab else { return }
            done = true
            self?.controller.onFinishLoad = nil
            self?.after(0.8, then)
        }
        controller.open(url, typed: true)
    }

    private func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }
}
