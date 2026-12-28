import AppKit
import BrowserCore
import WebKit

/// `ZeroBrowser --history-file h.json --session-file s.json --zoom-file z.json
///  --private-test out.png http://127.0.0.1:PORT/index.html` (serve Tests/PrivatePages;
/// the three files are throwaway, never the real ones).
///
/// Opens private windows (⇧⌘N) next to the normal one and checks: each private
/// window has its own in-memory cookies and storage (its tabs share them;
/// other private windows and normal windows never see them; a new private
/// window after closing one starts empty), private pages never reach history
/// or the session file, closing the last private window keeps the normal
/// session, and zoom in a private window stays in that window. Prints
/// PASS/FAIL per check, exits 0 only if all pass.
final class PrivateTest {
    let normal: BrowserWindowController
    let output: URL
    let page: URL
    let sessionFile: URL
    let zoomFile: URL
    private var failures = 0
    /// Unique per run: a mark left by an earlier run can't make a check pass.
    private let token = "t" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12).lowercased()
    private var app: AppDelegate? { NSApp.delegate as? AppDelegate }

    init(controller: BrowserWindowController, output: URL, page: URL, sessionFile: URL, zoomFile: URL) {
        normal = controller
        self.output = output
        self.page = TestPages.fresh(page)
        self.sessionFile = sessionFile
        self.zoomFile = zoomFile
    }

    private func check(_ ok: Bool, _ name: String) {
        print("private-test: \(ok ? "PASS" : "FAIL") \(name)")
        if !ok { failures += 1 }
    }

    private func url(_ q: String) -> URL {
        var c = URLComponents(url: page, resolvingAgainstBaseURL: false)
        // Keeps the run's query (TestPages.fresh): each run's URLs are new.
        let kept = c?.queryItems ?? []
        c?.queryItems = kept + [URLQueryItem(name: "w", value: q)]
        return c?.url ?? page
    }

    func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) { [weak self] in
            print("private-test: FAIL timed out"); self?.failures += 1; self?.finish()
        }
        let file = NSApp.mainMenu?.items.first { $0.submenu?.title == "File" }?.submenu
        let item = file?.items.first { $0.title == "New Private Window" }
        check(item?.keyEquivalent == "N" && item?.keyEquivalentModifierMask.intersection([.command, .shift, .option, .control]) == .command,
              "File menu has New Private Window, ⇧⌘N")
        check(!normal.isPrivate && normal.dataStore.isPersistent, "the normal window uses the persistent store")
        normal.window?.setFrameOrigin(NSPoint(x: 40, y: 40))
        // Answers given in normal windows before any private one opens.
        SiteExceptionStore.shared.popups.allow("inherited-\(token).example")
        SiteExceptionStore.shared.https.allowHTTP(for: "http-\(token).example")
        load(url("normal"), in: normal) { [self] in
            check(HistoryManager.shared.enabled, "history is on (throwaway file)")
            // The history checks below read `history`, which is empty until
            // the file has loaded (slow on a busy machine): wait for it, or a
            // missing normal visit is a false failure.
            HistoryManager.shared.whenLoaded { [self] in
                openPrivate { [self] p1 in firstPrivate(p1) }
            }
        }
    }

    private func firstPrivate(_ p1: BrowserWindowController) {
        check(p1.isPrivate && !p1.dataStore.isPersistent, "⇧⌘N opens a private window with an in-memory store")
        check(p1.dataStore !== normal.dataStore, "its store is not the normal one")
        check(p1.window?.title.hasSuffix(" — Private") == true && normal.window?.title.hasSuffix("Private") == false,
              "the window title says Private (Window menu, Mission Control): \(p1.window?.title ?? "nil")")
        check(p1.privateBadgeVisibleForTest && !normal.privateBadgeVisibleForTest, "the Private badge shows only in the private window")
        check(p1.window?.isRestorable == false && normal.window?.isRestorable == true,
              "macOS window restoration is off for the private window only")
        check(p1.current?.isPrivate == true && normal.current?.isPrivate == false, "its tabs know they are private")
        p1.current?.liveWebView?.evaluateJavaScript("document.body.innerText") { [self] v, _ in
            let text = v as? String ?? ""
            check(text.contains("Private window") && text.contains("erased"), "its start page explains what private keeps and erases")
            shoot(p1, suffix: "-start") { [self] in
                load(url("p1"), in: p1) { [self] in
                    js(p1, "setMark('\(token)')") { [self] mark in
                        check(mark.contains("\"cookie\":\"\(token)\"") && mark.contains("\"storage\":\"\(token)\""),
                              "a page in the private window stores a cookie and localStorage (\(mark))")
                        // A second tab in the same private window shares its session.
                        let t2 = p1.addTab(url: nil)
                        _ = t2
                        load(url("p1-tab2"), in: p1) { [self] in
                            js(p1, "readMark()") { [self] m in
                                check(m.contains(token), "another tab of the same private window sees it (\(m))")
                                exceptionsInPrivate(p1)
                            }
                        }
                    }
                }
            }
        }
    }

    /// Site exceptions: a private window starts with the normal pop-up
    /// answers but no "Continue to HTTP" one, and what it allows stays in it.
    private func exceptionsInPrivate(_ p1: BrowserWindowController) {
        let shared = SiteExceptionStore.shared
        check(normal.exceptions === shared && p1.exceptions !== shared && p1.exceptions.isPrivate,
              "the private window has its own site exceptions")
        check(p1.exceptions.popups.isAllowed("inherited-\(token).example"), "it starts with the pop-up sites you allowed")
        check(!p1.exceptions.https.isAllowedOverHTTP("http-\(token).example") && shared.https.isAllowedOverHTTP("http-\(token).example"),
              "but not with a \"Continue to HTTP\" exception: plain http is asked again")
        // The real menu action, on the private window's page (127.0.0.1).
        let site = p1.current?.committedURL?.host ?? ""
        p1.togglePopupException(nil)
        check(p1.exceptions.popups.isAllowed(site), "Always Allow Pop-ups in the private window allows \(site) there")
        check(!shared.popups.isAllowed(site), "normal windows don't get it")
        continueToHTTP(p1)
    }

    /// The real "Continue to HTTP Site" sheet in the private window. The host
    /// is under the reserved .test TLD: the load after Continue can't reach
    /// anything (it fails at DNS) and is stopped at once.
    private func continueToHTTP(_ p1: BrowserWindowController) {
        let shared = SiteExceptionStore.shared
        let host = "secret-\(token).test"
        guard let tab = p1.current, let http = URL(string: "http://\(host)/"), let https = URL(string: "https://\(host)/") else {
            check(false, "private window has a tab"); return finish()
        }
        p1.askHTTP(URLRequest(url: http), in: tab, httpsFailed: true)
        after(0.5) { [self] in
            let button = p1.window?.attachedSheet.flatMap { Self.button("Continue to HTTP Site", in: $0.contentView) }
            check(button != nil, "the private window asks before plain http (native sheet)")
            button?.performClick(nil)
            after(0.3) { [self] in
                tab.liveWebView?.stopLoading()
                check(p1.exceptions.https.isAllowedOverHTTP(host), "Continue to HTTP Site in the private window allows \(host) there")
                check(!shared.https.isAllowedOverHTTP(host) && normal.exceptions.https.decide(http, upgrading: []) == .upgrade(https),
                      "a normal window still upgrades it to HTTPS (the exception stays in the private window)")
                // Back to the test page for the zoom checks.
                load(url("p1-tab2"), in: p1) { [self] in zoomInPrivate(p1) }
            }
        }
    }

    private static func button(_ title: String, in view: NSView?) -> NSButton? {
        guard let view else { return nil }
        if let b = view as? NSButton, b.title == title { return b }
        for sub in view.subviews { if let b = button(title, in: sub) { return b } }
        return nil
    }

    private func zoomInPrivate(_ p1: BrowserWindowController) {
        let mgr = ZoomManager.shared
        p1.zoom(.zoomIn)
        let pz = p1.current?.liveWebView?.pageZoom ?? 0
        check(abs(pz - 1.1) < 0.001, "⌘+ in the private window zooms its page to 110% (got \(pz))")
        check(abs(mgr.factor(for: page) - 1) < 0.001, "the shared zoom settings don't change")
        check(abs((normal.current?.liveWebView?.pageZoom ?? 0) - 1) < 0.001, "the normal window's tab on the same site stays at 100%")
        // Another tab of the private window, same site: follows its window.
        guard let other = p1.tabs.first(where: { $0 !== p1.current }) else { check(false, "the private window has two tabs"); return finish() }
        p1.select(other)
        check(abs((other.liveWebView?.pageZoom ?? 0) - 1.1) < 0.001, "the private window's other tab on that site follows (\(other.liveWebView?.pageZoom ?? 0))")
        after(1.0) { [self] in // past the zoom save delay
            mgr.flush()
            check(!FileManager.default.fileExists(atPath: zoomFile.path), "no zoom file is written")
            shoot(p1, suffix: "-page") { [self] in titleStaysOut(p1) }
        }
    }

    /// A page already in history, opened in a private window, whose title
    /// changes there: the history entry keeps the normal title.
    private func titleStaysOut(_ p1: BrowserWindowController) {
        let normalURL = url("normal")
        let before = HistoryManager.shared.history.entries.values.first { $0.url == normalURL.absoluteString }?.title
        check(before == "Private window test page", "history has the normal visit's title (\(before ?? "nil"))")
        load(normalURL, in: p1) { [self] in
            js(p1, "document.title = 'secret-\(token)'") { [self] _ in
                after(0.6) { [self] in
                    check(p1.current?.title?.contains(token) == true, "control: the private tab took the new title (\(p1.current?.title ?? "nil"))")
                    let titles = HistoryManager.shared.history.entries.values.compactMap(\.title)
                    check(!titles.contains { $0.contains(token) }, "a title from a private window never reaches history")
                    secondPrivate(p1)
                }
            }
        }
    }

    private func secondPrivate(_ p1: BrowserWindowController) {
        openPrivate { [self] p2 in
            check(p2.dataStore !== p1.dataStore && !p2.dataStore.isPersistent, "a second private window gets its own store")
            load(url("p2"), in: p2) { [self] in
                js(p2, "readMark()") { [self] m in
                    check(!m.contains(token), "the second private window doesn't see the first one's cookie or storage (\(m))")
                    check(abs((p2.current?.liveWebView?.pageZoom ?? 0) - 1) < 0.001, "nor its zoom")
                    let site = p2.current?.committedURL?.host ?? ""
                    check(!p2.exceptions.popups.isAllowed(site) && !p2.exceptions.https.isAllowedOverHTTP("secret-\(token).example"),
                          "nor its pop-up and HTTP exceptions")
                    js(normal, "readMark()") { [self] m in
                        check(!m.contains(token), "the normal window doesn't see them either (\(m))")
                        downloadsStayInWindow(p1, p2)
                    }
                }
            }
        }
    }

    /// A file downloaded in a private window is listed in that window only;
    /// the screenshot shows its list. (Items are added directly:
    /// the download flow itself is covered by --download-test.)
    private func downloadsStayInWindow(_ p1: BrowserWindowController, _ p2: BrowserWindowController) {
        let mgr = DownloadManager.shared
        let name = "private-\(token).zip"
        mgr.addForTest(name: name, store: p1.exceptions)
        // Still running when the window closes: it must leave the list when it ends.
        mgr.addForTest(name: "running-\(token).zip", store: p1.exceptions, running: true)
        check(mgr.items(for: p1.exceptions).contains { $0.name == name }, "a private window's download is in its own list")
        check(!mgr.items(for: normal.exceptions).contains { $0.name == name } && !mgr.items(for: p2.exceptions).contains { $0.name == name },
              "not in the normal window's list or another private window's")
        check(p1.downloadsButtonVisibleForTest && !normal.downloadsButtonVisibleForTest && !p2.downloadsButtonVisibleForTest,
              "only the private window shows the Downloads button")
        p1.window?.makeKeyAndOrderFront(nil)
        p1.showDownloads(nil)
        after(0.4) { [self] in
            shoot(p1, suffix: "-downloads") { [self] in
                p1.showDownloads(nil) // toggles closed
                historyAndSession(p1, p2)
            }
        }
    }

    private func historyAndSession(_ p1: BrowserWindowController, _ p2: BrowserWindowController) {
        let urls = HistoryManager.shared.history.entries.values.map(\.url)
        check(urls.contains { $0.contains("w=normal") }, "the normal window's page is in history")
        check(!urls.contains { $0.contains("w=p") }, "no private page is in history (\(urls.count) entries)")
        let snap = SessionManager.shared.currentSnapshot()
        let sessionURLs = snap.windows.flatMap(\.tabs).map(\.url)
        check(snap.windows.count == 1 && sessionURLs.contains { $0.contains("w=normal") }, "the session holds the normal window only")
        check(!sessionURLs.contains { $0.contains("w=p") }, "no private tab is in the session")
        SessionManager.shared.saveNow()
        let saved = (try? String(contentsOf: sessionFile, encoding: .utf8)) ?? ""
        check(saved.contains("w=normal") && !saved.contains("w=p"), "the session file on disk has no private page")
        // Close both private windows: the normal session must survive.
        weak var p1Store = p1.exceptions
        weak var p1Ctl = p1; weak var p1Data = p1.dataStore; weak var p2Ctl = p2
        p2.window?.performClose(nil)
        p1.window?.performClose(nil)
        after(0.8) { [self] in
            check(app?.windows.contains { $0.isPrivate } == false, "closed private windows are released")
            let mgr = DownloadManager.shared
            check(!mgr.items.contains { $0.name == "private-\(token).zip" }, "their finished downloads left the list with them")
            check(mgr.items.contains { $0.name == "running-\(token).zip" } && !mgr.items(for: normal.exceptions).contains { $0.name.contains(token) },
                  "a running one keeps going, listed nowhere")
            mgr.finishForTest(name: "running-\(token).zip")
            check(!mgr.items.contains { $0.name.contains(token) }, "and leaves when it ends")
            check(p1Ctl == nil && p2Ctl == nil, "the closed private windows are freed")
            check(p1Data == nil, "and so is the first one's in-memory cookie and storage store")
            check(p1Store == nil, "the closed private window's exceptions are freed")
            SessionManager.shared.saveNow()
            let after = (try? String(contentsOf: sessionFile, encoding: .utf8)) ?? ""
            check(after.contains("w=normal"), "closing the private windows keeps the normal session")
            reopen()
        }
    }

    private func reopen() {
        openPrivate { [self] p3 in
            load(url("p3"), in: p3) { [self] in
                js(p3, "readMark()") { [self] m in
                    check(!m.contains(token), "a new private window after closing the others starts empty (\(m))")
                    let urls = HistoryManager.shared.history.entries.values.map(\.url)
                    check(!urls.contains { $0.contains("w=p") }, "still no private page in history")
                    lastNormalClosed()
                }
            }
        }
    }

    /// The last normal window closes while a private one stays open: like
    /// any last window, it must come back next launch.
    private func lastNormalClosed() {
        normal.window?.performClose(nil)
        after(0.8) { [self] in
            SessionManager.shared.saveNow() // as on quit
            let saved = (try? String(contentsOf: sessionFile, encoding: .utf8)) ?? ""
            check(saved.contains("w=normal") && !saved.contains("w=p"),
                  "closing the last normal window with a private one open keeps it in the session")
            finish()
        }
    }

    private func finish() {
        print("private-test: \(failures == 0 ? "ALL PASS" : "\(failures) FAILED")")
        let code: Int32 = failures == 0 ? 0 : 1
        HistoryManager.shared.saveNow(wait: true)
        ZoomManager.shared.flush()
        DispatchQueue.main.async { exit(code) }
    }

    // MARK: Helpers

    /// Through the menu action, the path ⇧⌘N takes.
    private func openPrivate(_ then: @escaping (BrowserWindowController) -> Void) {
        let before = Set((app?.windows ?? []).map(ObjectIdentifier.init))
        NSApp.sendAction(#selector(AppDelegate.newPrivateWindow(_:)), to: nil, from: nil)
        after(0.8) { [self] in
            guard let w = app?.windows.first(where: { !before.contains(ObjectIdentifier($0)) }) else {
                check(false, "a new window opened"); return finish()
            }
            w.window?.setFrameOrigin(NSPoint(x: 80, y: 80))
            then(w)
        }
    }

    private func js(_ wc: BrowserWindowController, _ script: String, _ then: @escaping (String) -> Void) {
        guard let wv = wc.current?.liveWebView else { then(""); return }
        wv.evaluateJavaScript(script) { v, e in then(v as? String ?? "error: \(e?.localizedDescription ?? "?")") }
    }

    private func shoot(_ wc: BrowserWindowController, suffix: String, then: @escaping () -> Void) {
        let base = output.deletingPathExtension().path
        let url = URL(fileURLWithPath: base + suffix + ".png")
        SelfTest.writeWindowPNG(of: wc, to: url) { error in
            if let error { print("private-test: screenshot failed \(error)") } else { print("private-test: wrote \(url.path)") }
            then()
        }
    }

    private func load(_ url: URL, in wc: BrowserWindowController, then: @escaping () -> Void) {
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
