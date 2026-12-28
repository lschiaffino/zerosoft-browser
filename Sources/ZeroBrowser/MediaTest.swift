import AppKit
import BrowserCore
import WebKit

/// `ZeroBrowser --media-test out.png http://127.0.0.1:PORT/index.html`
/// (serve Tests/MediaPages with `python3 -m http.server --bind :: PORT`, so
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
        // A fresh query per run: WebKit's disk cache must not answer with
        // another suite's page served earlier on the same port.
        var c = URLComponents(url: page, resolvingAgainstBaseURL: false)!
        c.queryItems = [URLQueryItem(name: "run", value: UUID().uuidString)]
        self.page = c.url!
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
                        check(decisions.last?.decision == "deny:backgroundTab", "a background tab is refused without a sheet (\(decisions.last?.decision ?? "-"))")
                        controller.close(other, remember: false)
                        if let main { controller.select(main) }
                        after(0.5) { [self] in
                            ask("v3", "video")
                            noSheet { [self] in
                                check(decisions.last?.decision == "grant:remembered", "the camera grant outlives the typed address (until quit)")
                                ask("a4", "audio")
                                waitForSheet { [self] sheet in
                                    check(sheet != nil, "a dismissed question isn't remembered as a refusal")
                                    if let sheet { button(sheet, "Don\u{2019}t Allow")?.performClick(nil) }
                                    after(0.5) { [self] in finish() }
                                }
                            }
                        }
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
