import AppKit
import BrowserCore
import WebKit

/// `ZeroBrowser --linkstatus-test out.png http://127.0.0.1:PORT/index.html`
/// (serve Tests/LinkStatusPages). Moves the pointer over the page's links
/// with real mouse-moved events and checks the status bubble:
/// - a plain link shows its host in bold and its path after it;
/// - `http://paypal.com:secret@host/` shows only the real host;
/// - a lookalike IDN host shows its `xn--` form and a warning;
/// - a script link says so without its code; a mailto says "Email to";
/// - a very long link stays within half the page, with the host whole;
/// - off a link it goes away; ⌘ held says "Open in a new tab";
/// - it moves to the right when the pointer is in the bottom-left corner;
/// - it goes when the tab changes or the page navigates, a tab behind
///   never shows one, and it never takes clicks;
/// - in Reader (article.html) its links get the same bubble, the page
///   under it never reports, and closing Reader hides it;
/// - in a pinned tab (pinned.html) another site's link says it opens in a
///   new tab; the same site, a frame's link and ⌘ held don't.
/// Prints PASS/FAIL per check, exits 0 only if all pass.
final class LinkStatusTest {
    let controller: BrowserWindowController
    let output: URL
    let page: URL
    private var failures = 0
    private var bubble: LinkStatusBubble { controller.linkStatus }

    init(controller: BrowserWindowController, output: URL, page: URL) {
        self.controller = controller
        self.output = output
        self.page = page
    }

    private func check(_ ok: Bool, _ name: String) {
        print("linkstatus-test: \(ok ? "PASS" : "FAIL") \(name)")
        if !ok { failures += 1 }
    }

    func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) { [weak self] in
            print("linkstatus-test: FAIL timed out"); self?.failures += 1; self?.finish()
        }
        check(bubble.superview == nil || bubble.isHidden, "no bubble before any hover")
        load(page) { [self] in plain() }
    }

    private var hostPort: String { "\(page.host ?? ""):\(page.port ?? 80)" }

    private func plain() {
        hover("plain") { [self] in
            check(bubble.line?.host == hostPort && bubble.line?.rest == "/other.html?x=1" && bubble.line?.lead == "http://",
                  "a plain link: host then path (\(bubble.line?.text ?? "none"))")
            check(bubble.hitTest(NSPoint(x: 5, y: 5)) == nil, "the bubble never takes clicks")
            check(controller.webContainer.subviews.last === bubble, "the bubble is over the page")
            let page = controller.current?.liveWebView?.frame ?? .zero
            let nearBottom = controller.webContainer.isFlipped ? abs(bubble.frame.maxY - page.maxY) < 20 : abs(bubble.frame.minY - page.minY) < 20
            check(bubble.frame.minX < page.midX && nearBottom,
                  "it sits in the page's bottom-left corner (\(bubble.frame), page \(page))")
            hover("userinfo") { [self] in
                let t = bubble.line?.text ?? ""
                check(bubble.line?.host == hostPort && !t.contains("paypal") && !t.contains("secret"),
                      "user:password@ before the host is never shown (\(t))")
                lookalike()
            }
        }
    }

    private func lookalike() {
        hover("look") { [self] in
            check(bubble.line?.host == "xn--pple-43d.com" && bubble.line?.warning == "looks like apple.com",
                  "a lookalike host: xn-- form and a warning (\(bubble.line?.text ?? "none"))")
            shoot(suffix: ".lookalike") { [self] in
                hover("js") { [self] in
                    check(bubble.line?.text == "Runs a script on this page", "a script link says so, without its code (\(bubble.line?.text ?? "none"))")
                    hover("mail") { [self] in
                        check(bubble.line?.text == "Email to someone@example.com", "a mailto link (\(bubble.line?.text ?? "none"))")
                        linkText()
                    }
                }
            }
        }
    }

    /// Link text that is an address: warned only when it names another site.
    private func linkText() {
        hover("says") { [self] in
            check(bubble.line?.warning == "link text says paypal.com" && bubble.line?.host == hostPort,
                  "text paypal.com on a link to another site: warned (\(bubble.line?.text ?? "none"))")
            shoot(suffix: ".says") { [self] in
                hover("sayssame") { [self] in
                    check(bubble.line?.warning == nil, "text naming the site it opens: no warning (\(bubble.line?.text ?? "none"))")
                    hover("saysfile") { [self] in
                        check(bubble.line?.warning == nil, "text like report.pdf isn't taken for an address (\(bubble.line?.text ?? "none"))")
                        narrow()
                    }
                }
            }
        }
    }

    /// A host longer than a narrow window's bubble: it wraps, whole.
    private func narrow() {
        guard let w = controller.window else { return long() }
        let old = w.frame
        w.setFrame(NSRect(x: old.minX, y: old.minY, width: 420, height: old.height), display: true)
        w.contentView?.layoutSubtreeIfNeeded()
        after(0.5) { [self] in
            hover("longhost") { [self] in
                let page = controller.current?.liveWebView?.frame ?? .zero
                check(bubble.line?.host.hasSuffix(".evil.example") == true && bubble.frame.height > 30,
                      "a long host in a narrow window wraps onto more lines (\(bubble.frame.height) pt)")
                check(bubble.frame.maxX <= page.maxX && bubble.frame.minX >= page.minX, "and stays inside the page")
                shoot(suffix: ".narrow") { [self] in
                    w.setFrame(old, display: true)
                    check(bubble.isHidden, "a resize hides it (it was placed for the old size)")
                    after(0.5) { [self] in long() }
                }
            }
        }
    }

    private func long() {
        hover("long") { [self] in
            let page = controller.current?.liveWebView?.frame ?? .zero
            check(bubble.frame.width <= max(160, page.width / 2) + 1, "a long link stays within half the page (\(bubble.frame.width) of \(page.width))")
            check(bubble.line?.host == hostPort && (bubble.line?.rest.hasSuffix("…") ?? false), "its host is whole, its path cut")
            let short = bubble.frame
            check(!bubble.expanded, "not expanded at first")
            shoot(suffix: ".long") { [self] in
                after(BrowserWindowController.linkStatusExpandDelay + 0.4) { [self] in
                    check(bubble.expanded && bubble.frame.width > short.width + 100 && bubble.frame.height > short.height,
                          "held on the link, it shows the whole address (\(short.size) → \(bubble.frame.size))")
                    check(bubble.frame.maxX <= page.maxX && bubble.frame.minY >= page.minY, "the wide bubble stays inside the page")
                    shoot(suffix: ".expanded") { [self] in
                        // The pointer onto the wide bubble (same link): it shrinks back.
                        if let last = controller.linkStatusLast {
                            controller.updateLinkStatus(last.url, label: last.label, keys: last.keys,
                                                        pointer: NSPoint(x: bubble.frame.midX, y: bubble.frame.midY))
                        }
                        check(!bubble.expanded && bubble.frame.width <= page.width / 2 + 1, "the pointer on the wide bubble shrinks it")
                        // Another link: back to the short form.
                        hover("plain") { [self] in
                            check(!bubble.expanded && bubble.frame.height < 30, "the next link starts short again")
                            // A link that fits never expands.
                            after(BrowserWindowController.linkStatusExpandDelay + 0.4) { [self] in
                                check(!bubble.expanded, "a link that fits is left as it is")
                                offLink()
                            }
                        }
                    }
                }
            }
        }
    }

    private func offLink() {
        hover("empty", expectLink: false) { [self] in
            after(0.4) { [self] in
                check(bubble.isHidden, "off a link the bubble goes")
                hover("plain", flags: .command) { [self] in
                    check(bubble.line?.action == "Open in a new tab: ", "⌘ held: Open in a new tab (\(bubble.line?.text ?? "none"))")
                    hover("plain", flags: .option) { [self] in
                        check(bubble.line?.action == "Download: ", "⌥ held: Download (\(bubble.line?.text ?? "none"))")
                        corner()
                    }
                }
            }
        }
    }

    private func corner() {
        hover("corner") { [self] in
            let page = controller.current?.liveWebView?.frame ?? .zero
            check(bubble.frame.midX > page.midX, "with the pointer in the bottom-left corner it moves right (\(bubble.frame))")
            shoot(suffix: ".corner") { [self] in tabSwitch() }
        }
    }

    private func tabSwitch() {
        // A long link, so the switch lands inside its expand wait.
        hover("long") { [self] in
            guard let first = controller.current else { check(false, "a tab"); return finish() }
            let other = controller.addTab(url: nil)
            check(bubble.isHidden, "switching tabs hides it")
            // A tab behind reports a hover: nothing shows.
            // Checked at once: the new tab's own no-link hover would hide a
            // wrongly shown bubble a moment later.
            controller.pageHover(first.webView, element: FakeHit(page), flags: 0, userInfo: nil)
            check(bubble.isHidden, "a tab behind never shows a bubble")
            // The stand-in does work for the tab in front.
            controller.pageHover(other.webView, element: FakeHit(page), flags: 0, userInfo: nil)
            check(!bubble.isHidden && bubble.line?.host == hostPort, "the same hover from the tab in front shows one")
            controller.hideLinkStatus()
            after(BrowserWindowController.linkStatusExpandDelay + 0.3) { [self] in
                check(bubble.isHidden && !bubble.expanded, "a switch during the expand wait: nothing expands later")
                controller.select(first)
                _ = other
                navigation()
            }
        }
    }

    private func navigation() {
        hover("plain") { [self] in
            check(!bubble.isHidden, "shown again on the first tab")
            load(page.deletingLastPathComponent().appendingPathComponent("other.html")) { [self] in
                check(bubble.isHidden, "a new page hides it")
                load(page) { [self] in statusBarToggle() }
            }
        }
    }

    /// View ▸ Hide Status Bar (⌘/): the bubble goes at once and stays away;
    /// Show Status Bar brings it back. The title follows.
    private func statusBarToggle() {
        let item = NSApp.mainMenu?.items.compactMap(\.submenu).first { $0.title == "View" }?
            .items.first { $0.action == #selector(BrowserWindowController.toggleStatusBar(_:)) }
        check(item?.keyEquivalent == "/" && item?.keyEquivalentModifierMask == .command, "View has the status bar item on ⌘/")
        if let item { _ = controller.validateMenuItem(item) }
        check(item?.title == "Hide Status Bar", "it says Hide Status Bar while shown (\(item?.title ?? "none"))")
        hover("plain") { [self] in
            check(!bubble.isHidden, "shown before hiding")
            // ⌘/ as a key equivalent through the menu bar.
            let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime,
                                     windowNumber: controller.window?.windowNumber ?? 0, context: nil, characters: "/",
                                     charactersIgnoringModifiers: "/", isARepeat: false, keyCode: 44)
            let handled = e.map { NSApp.mainMenu?.performKeyEquivalent(with: $0) ?? false } ?? false
            check(handled && !BrowserWindowController.showsStatusBar, "⌘/ hides the status bar")
            check(bubble.isHidden, "the bubble goes at once")
            if let item { _ = controller.validateMenuItem(item) }
            check(item?.title == "Show Status Bar", "the item then says Show Status Bar")
            check(!BrowserSettings.showsStatusBar(in: AppSettings.defaults), "the choice is remembered")
            hover("look", expectLink: false) { [self] in
                check(bubble.isHidden, "hidden, hovering a link shows nothing")
                controller.toggleStatusBar(nil)
                hover("plain") { [self] in
                    check(!bubble.isHidden && BrowserWindowController.showsStatusBar, "Show Status Bar brings it back")
                    reader()
                }
            }
        }
    }

    /// Reader view (⇧⌘R): its links get the same bubble, with the same
    /// link-text warning; the page under it never reports; ⌥ says no
    /// Download (Reader opens as usual); closing Reader hides the bubble.
    private func reader() {
        load(page.deletingLastPathComponent().appendingPathComponent("article.html")) { [self] in
            waitFor({ [self] in controller.current?.readerAvailable == true }, "Reader offered") { [self] in
                // A bubble from the page: opening Reader takes it away.
                if let wv = controller.current?.liveWebView {
                    controller.pageHover(wv, element: FakeHit(page), flags: 0, userInfo: nil)
                }
                check(!bubble.isHidden, "a page link's bubble before opening Reader")
                var opened = false
                controller.readerOpenedForTest = { [self] article, _ in
                    guard !opened else { return }
                    opened = true
                    controller.readerOpenedForTest = nil
                    check(article != nil, "the article opens in Reader")
                    // Called just before the Reader view goes on screen.
                    waitFor({ [self] in controller.readerViewStorage?.superview != nil && controller.readerViewStorage?.isLoaded == true },
                            "Reader loaded") { [self] in
                        guard let rv = controller.readerViewStorage, let tab = controller.current else {
                            check(false, "a Reader view"); return finish()
                        }
                        check(bubble.isHidden, "opening Reader hides the page's bubble")
                        check(controller.hoverableWebView === rv.webView, "Reader's web view is the one the bubble follows")
                        hover(text: "the other page", in: rv.webView) { [self] in
                            check(bubble.line?.host == hostPort && bubble.line?.rest == "/other.html?r=1",
                                  "a link in Reader: host then path (\(bubble.line?.text ?? "none"))")
                            shoot(suffix: ".reader") { [self] in
                                hover(text: "paypal.com", in: rv.webView) { [self] in
                                    check(bubble.line?.warning == "link text says paypal.com",
                                          "Reader: link text naming another site is warned (\(bubble.line?.text ?? "none"))")
                                    hover(text: "the other page", in: rv.webView, flags: .option,
                                          until: { $0.rest == "/other.html?r=1" }) { [self] in
                                        check(bubble.line?.rest == "/other.html?r=1" && bubble.line?.action == nil,
                                              "Reader: ⌥ held says no Download (\(bubble.line?.text ?? "none"))")
                                        hover(text: "the other page", in: rv.webView, flags: .command,
                                              until: { $0.action != nil }) { [self] in
                                            check(bubble.line?.action == "Open in a new tab: ",
                                                  "Reader: ⌘ held: Open in a new tab (\(bubble.line?.text ?? "none"))")
                                            readerClose(rv, tab)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                controller.toggleReader(nil)
            }
        }
    }

    private func readerClose(_ rv: ReaderView, _ tab: Tab) {
        controller.hideLinkStatus()
        // The page under Reader reports a hover: nothing shows.
        controller.pageHover(tab.webView, element: FakeHit(page), flags: 0, userInfo: nil)
        check(bubble.isHidden, "the page under Reader never shows a bubble")
        controller.pageHover(rv.webView, element: FakeHit(page), flags: 0, userInfo: nil)
        check(!bubble.isHidden, "shown from Reader before closing it")
        controller.toggleReader(nil)
        check(tab.readerHTML == nil && bubble.isHidden, "closing Reader hides the bubble")
        controller.pageHover(rv.webView, element: FakeHit(page), flags: 0, userInfo: nil)
        check(bubble.isHidden, "a closed Reader view never shows one")
        controller.pageHover(tab.webView, element: FakeHit(page), flags: 0, userInfo: nil)
        check(!bubble.isHidden, "the page shows it again once Reader is closed")
        pinnedTab()
    }

    /// A pinned tab opens another site's link in a new tab in front: the
    /// bubble says so for the page's own links, not for the same site, a
    /// frame's link, or once unpinned (pinned.html).
    private func pinnedTab() {
        load(page.deletingLastPathComponent().appendingPathComponent("pinned.html")) { [self] in
            guard let tab = controller.current else { check(false, "a tab"); return finish() }
            controller.setPinned(tab, true)
            check(tab.isPinned, "the tab is pinned")
            hover("away") { [self] in
                check(bubble.line?.action == "Open in a new tab and show it: " && bubble.line?.host == "www.example.com",
                      "pinned: another site's link says it opens in a new tab (\(bubble.line?.text ?? "none"))")
                shoot(suffix: ".pinned") { [self] in
                    hover("same") { [self] in
                        check(bubble.line?.action == nil, "pinned: the same site's link opens as usual (\(bubble.line?.text ?? "none"))")
                        hover("f") { [self] in
                            check(bubble.line?.rest == "/framed" && bubble.line?.action == nil,
                                  "pinned: a frame's link stays in its frame (\(bubble.line?.text ?? "none"))")
                            hover("away", flags: .command) { [self] in
                                check(bubble.line?.action == "Open in a new tab: ", "pinned: ⌘ held wins (\(bubble.line?.text ?? "none"))")
                                controller.setPinned(tab, false)
                                hover("away") { [self] in
                                    check(bubble.line?.action == nil, "unpinned: as usual again (\(bubble.line?.text ?? "none"))")
                                    finish()
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: Helpers

    /// Like `hover(_:)`, for the link whose text is `text` in `wv` (Reader
    /// runs no page script: this is the browser's own evaluate).
    /// `until`: the line the hover must bring (held keys alone don't change the line).
    private func hover(text: String, in wv: WKWebView, flags: NSEvent.ModifierFlags = [],
                       until: @escaping (LinkStatus.Line) -> Bool = { _ in true }, then: @escaping () -> Void) {
        let js = "(() => { const a = [...document.querySelectorAll('a')].find(e => e.textContent === '\(text)');"
            + " if (!a) return ''; const r = a.getBoundingClientRect();"
            + " return JSON.stringify({x: r.left + r.width / 2, y: r.top + r.height / 2}); })()"
        wv.evaluateJavaScript(js) { [self] r, _ in
            guard let s = r as? String, let d = s.data(using: .utf8),
                  let o = try? JSONSerialization.jsonObject(with: d) as? [String: Double],
                  let x = o["x"], let y = o["y"] else { check(false, "rect of \(text)"); return then() }
            let before = bubble.line
            controller.hoverPointForTest = nil
            sendMove(to: wv, at: NSPoint(x: x, y: y), flags: flags)
            waitFor({ [self] in
                guard !bubble.isHidden, let line = bubble.line else { return false }
                return (line != before || !flags.isEmpty) && until(line)
            }, "bubble for \(text)") {
                self.after(0.1, then)
            }
        }
    }

    /// Stands in for `_WKHitTestResult` (the bubble reads only absoluteLinkURL).
    final class FakeHit: NSObject {
        @objc let absoluteLinkURL: URL?
        init(_ url: URL?) { absoluteLinkURL = url }
    }

    /// Moves the pointer to the middle of element `id` with a real
    /// mouse-moved event, then waits for the bubble to show (or not).
    private func hover(_ id: String, flags: NSEvent.ModifierFlags = [], expectLink: Bool = true, then: @escaping () -> Void) {
        guard let wv = controller.current?.liveWebView else { check(false, "a web view"); return then() }
        wv.evaluateJavaScript("rect('\(id)')") { [self] r, _ in
            guard let s = r as? String, let d = s.data(using: .utf8),
                  let o = try? JSONSerialization.jsonObject(with: d) as? [String: Double],
                  let x = o["x"], let y = o["y"] else { check(false, "rect of \(id)"); return then() }
            let before = bubble.line
            // Away first, so the same link hovered twice still reports.
            controller.hoverPointForTest = nil
            sendMove(to: wv, at: NSPoint(x: x, y: y), flags: flags)
            guard expectLink else { return after(0.3, then) }
            waitFor({ [self] in !bubble.isHidden && bubble.line != nil && (bubble.line != before || !flags.isEmpty) }, "bubble for \(id)") {
                self.after(0.1, then)
            }
        }
    }

    /// `p` in CSS pixels of the page (zoom 1).
    private func sendMove(to wv: WKWebView, at p: NSPoint, flags: NSEvent.ModifierFlags) {
        let local = wv.isFlipped ? p : NSPoint(x: p.x, y: wv.bounds.height - p.y)
        let inWindow = wv.convert(local, to: nil)
        controller.hoverPointForTest = controller.webContainer.convert(inWindow, from: nil)
        guard let w = wv.window, let e = NSEvent.mouseEvent(with: .mouseMoved, location: inWindow, modifierFlags: flags,
                                                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber,
                                                           context: nil, eventNumber: 0, clickCount: 0, pressure: 0) else { return }
        // A plain mouseMoved: is dropped by WebKit when the real pointer
        // is elsewhere (headless runs); its testing SPI delivers it.
        let sim = NSSelectorFromString("_simulateMouseMove:")
        guard wv.responds(to: sim) else { check(false, "WebKit has _simulateMouseMove:"); return }
        wv.perform(sim, with: e)
    }

    private func shoot(suffix: String, then: @escaping () -> Void) {
        let base = output.deletingPathExtension().path
        let url = URL(fileURLWithPath: base + suffix + ".png")
        SelfTest.writeWindowPNG(of: controller, to: url) { error in
            if let error { print("linkstatus-test: screenshot failed \(error)") } else { print("linkstatus-test: wrote \(url.path)") }
            then()
        }
    }

    private func waitFor(_ cond: @escaping () -> Bool, _ name: String, tries: Int = 40, _ then: @escaping () -> Void) {
        if cond() { return then() }
        if tries == 0 { check(false, "\(name) within 4 s"); return then() }
        after(0.1) { [self] in waitFor(cond, name, tries: tries - 1, then) }
    }

    private func load(_ url: URL, then: @escaping () -> Void) {
        var done = false
        controller.onFinishLoad = { [weak self] _ in
            guard !done else { return }
            done = true
            self?.controller.onFinishLoad = nil
            self?.after(0.3, then)
        }
        controller.open(url, typed: true)
    }

    private func finish() {
        print("linkstatus-test: \(failures == 0 ? "ALL PASS" : "\(failures) FAILED")")
        let code: Int32 = failures == 0 ? 0 : 1
        DispatchQueue.main.async { exit(code) }
    }

    private func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }
}
