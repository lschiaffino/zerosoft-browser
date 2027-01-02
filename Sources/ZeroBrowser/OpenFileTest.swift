import AppKit
import BrowserCore
import WebKit

/// `ZeroBrowser --openfile-test out.png /abs/path/Tests/OpenFilePages` (no
/// server: local files). Checks File ▸ Open File… (⌘O): Cancel changes
/// nothing; a local page opens in the start-page tab, its scripts run but
/// it reads no other file (the one next to it, /etc/hosts, a frame of it); a web archive opens in a new tab with
/// its scripts off; other kinds and folders are refused; a file tab comes
/// back after sleeping; nothing goes into history. Prints PASS/FAIL per
/// check, exits 0 only if all pass.
final class OpenFileTest {
    let controller: BrowserWindowController
    let output: URL
    let dir: URL
    private var failures = 0

    init(controller: BrowserWindowController, output: URL, dir: URL) {
        self.controller = controller
        self.output = output
        self.dir = dir
    }

    private var page: URL { dir.appendingPathComponent("page.html") }
    private var archive: URL { dir.appendingPathComponent("archive.webarchive") }

    private func check(_ ok: Bool, _ name: String) {
        print("openfile-test: \(ok ? "PASS" : "FAIL") \(name)")
        if !ok { failures += 1 }
    }

    private var menuItem: NSMenuItem? {
        NSApp.mainMenu?.items.first { $0.submenu?.title == "File" }?.submenu?.items.first { $0.title == "Open File…" }
    }

    /// File ▸ Open File… with the panel answered by `choice`.
    private func choose(_ choice: URL?) {
        controller.openFilePanelForTest = { choice }
        controller.openFile(nil)
        controller.openFilePanelForTest = nil
    }

    /// Waits until the current tab's title starts with `prefix` and its
    /// scripts are done (the title stops changing), up to 10 s.
    private func waitTitle(_ prefix: String, _ tries: Int = 50, then: @escaping () -> Void) {
        let t = controller.current?.liveWebView?.title ?? ""
        if (t.hasPrefix(prefix) && !t.hasSuffix("+js")) || tries == 0 { return DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: then) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [self] in waitTitle(prefix, tries - 1, then: then) }
    }

    func run() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) { [weak self] in
            print("openfile-test: FAIL timed out"); self?.failures += 1; self?.finish()
        }
        let item = menuItem
        check(item != nil && item?.keyEquivalent == "o" && item?.keyEquivalentModifierMask == .command, "File ▸ Open File… exists, ⌘O")
        check(item.map { controller.validateMenuItem($0) } == true, "enabled")
        check(controller.current?.showsStartPage == true, "starts on the start page")
        choose(nil)
        check(controller.tabs.count == 1 && controller.current?.showsStartPage == true, "Cancel changes nothing")
        choose(page)
        check(controller.tabs.count == 1, "a file opens in the start-page tab, no new tab")
        waitTitle("Local page") { [self] in localPage() }
    }

    private func localPage() {
        let wv = controller.current?.liveWebView
        let title = wv?.title ?? ""
        check(wv?.url?.isFileURL == true && wv?.url?.lastPathComponent == "page.html", "the file is on screen (\(wv?.url?.absoluteString ?? "nil"))")
        check(title.hasPrefix("Local page +js read:"), "a local page's own script runs (\(title))")
        check(readsNothing(title), "its script reads no other file: not the one next to it, /etc/hosts or a frame of it (\(title))")
        check(!HistoryManager.shared.history.entries.values.contains { $0.url.lowercased().hasPrefix("file") }, "nothing in history")
        check(controller.shareableURL == nil, "Share… is greyed out for a local file")
        choose(archive)
        check(controller.tabs.count == 2, "another file opens in a new tab")
        waitTitle("Archive page") { [self] in archivePage() }
    }

    private func archivePage() {
        let wv = controller.current?.liveWebView
        let title = wv?.title ?? ""
        check(title == "Archive page", "a web archive's scripts don't run (title \(title))")
        wv?.evaluateJavaScript("document.body.innerText", in: nil, in: Tab.agentWorld) { [self] result in
            let text = (try? result.get()) as? String ?? ""
            check(text.contains("ARCHIVEMARK") && !text.contains("JS RAN"), "its saved content shows, untouched by its scripts")
            if let window = controller.window, WindowShot.write(window, to: output) { print("openfile-test: wrote \(output.path)") }
            refused()
        }
    }

    private func refused() {
        let before = controller.tabs.count
        controller.openLocalFile(dir) // a folder
        controller.openLocalFile(dir.appendingPathComponent("tool.command")) // not a page
        controller.openLocalFile(URL(string: "https://example.com/page.html")!)
        check(controller.tabs.count == before, "folders, other kinds and web addresses are refused")
        // The archive was opened last: it's the current tab; put the page's to sleep.
        guard let pageTab = controller.tabs.first, pageTab !== controller.current else { check(false, "two tabs"); return finish() }
        pageTab.suspend(canSleep: { true }) { [self] slept in
            check(slept && pageTab.liveWebView == nil, "the page's tab goes to sleep")
            controller.select(pageTab)
            waitTitle("Local page") { [self] in
                let title = controller.current?.liveWebView?.title ?? ""
                check(controller.current === pageTab && title.hasPrefix("Local page +js read:") && readsNothing(title),
                      "it wakes with the file loaded again, still reading no other file (\(title))")
                elsewhere(pageTab)
            }
        }
    }

    /// The file page sends the tab to another file: refused. The agent
    /// won't read the file tab.
    private func elsewhere(_ tab: Tab) {
        let wv = tab.liveWebView
        wv?.evaluateJavaScript("location.href = 'secret.txt'; 1") { _, _ in }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [self] in
            check(wv?.url?.lastPathComponent == "page.html" && wv?.isLoading == false, "the page can't send the tab to another file (\(wv?.url?.lastPathComponent ?? "nil"))")
            controller.sidebar.run(instruction: "summarize this page") { [self] in
                let out = controller.sidebar.outputText
                check(out.contains("doesn't read files") && !out.contains("LOCALMARK"), "the agent doesn't read a local file (\(controller.sidebar.statusText))")
                backList(tab)
            }
        }
    }

    /// The user's Back and Reload onto files: each reissued through Open
    /// File…'s own load (read access to that file alone), the archive still
    /// without its scripts. The page's own history.back() and reload() onto
    /// a file: refused. A #fragment jump within the file: allowed.
    private func backList(_ tab: Tab) {
        tab.load(archive)
        waitTitle("Archive page") { [self] in
            let before = tab.fileReissuesForTest
            controller.goBack(nil)
            waitTitle("Local page") { [self] in
                let wv = tab.liveWebView
                let title = wv?.title ?? ""
                check(wv?.url?.lastPathComponent == "page.html" && readsNothing(title) && tab.fileReissuesForTest == before + 1,
                      "the user's Back to a file: reissued with read access to it alone (\(title), \(tab.fileReissuesForTest - before) reissued)")
                let list = wv?.backForwardList
                check(list?.backList.isEmpty == false, "the tab keeps a back list")
                anchors(tab, before: before + 1)
            }
        }
    }

    private func pageHistory(_ tab: Tab, before: Int) {
        let wv = tab.liveWebView
        wv?.evaluateJavaScript("history.back(); 1") { _, _ in }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [self] in
            check(wv?.url?.lastPathComponent == "page.html" && tab.fileReissuesForTest == before,
                  "the page's own history.back() onto a file: refused (\(wv?.url?.lastPathComponent ?? "nil"))")
            wv?.evaluateJavaScript("location.reload(); 1") { _, _ in }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [self] in
                check(tab.fileReissuesForTest == before && (wv?.title ?? "").hasPrefix("Local page +js read:"), "the page's own reload(): refused, the page stays")
                // After those refusals an anchor still scrolls the same document.
                let jumps = tab.fileFragmentJumpsForTest
                wv?.evaluateJavaScript("window.zsMark = 9; location.hash = 'top'; 1") { _, _ in
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [self] in
                        wv?.evaluateJavaScript("window.zsMark === 9") { [self] r, _ in
                            check(r as? Bool == true && wv?.url?.fragment == "top" && tab.fileFragmentJumpsForTest == jumps + 1 && tab.fileReissuesForTest == before,
                                  "after the page's refused history.back() and reload(), an anchor still scrolls the same document (\(String(describing: r)))")
                            userReload(tab, before: before)
                        }
                    }
                }
            }
        }
    }

    /// In-page anchors, as in Safari and Chrome: `location.hash`, a link's
    /// #fragment, the page's history.back() and the user's Back between the
    /// file's own entries scroll the same document (a page-world marker
    /// survives, nothing is reissued). Only the first two ask the policy.
    /// A link to the file itself without a fragment, or with a query, is
    /// still refused.
    private func anchors(_ tab: Tab, before: Int) {
        guard let wv = tab.liveWebView else { check(false, "the page tab is live"); return finish() }
        let jumps = tab.fileFragmentJumpsForTest
        // Reads "fragment|scrollY|marker" of the page on screen.
        let state = { (then: @escaping (String, Double, Bool) -> Void) in
            wv.evaluateJavaScript("[location.hash, window.scrollY, window.zsMark === 42]") { r, _ in
                let a = r as? [Any] ?? []
                then(a.first as? String ?? "?", (a.count > 1 ? a[1] as? Double : nil) ?? -1, (a.count > 2 ? a[2] as? Bool : nil) ?? false)
            }
        }
        let frag = { wv.url?.fragment ?? "" }
        let step = { (js: String, then: @escaping () -> Void) in
            wv.evaluateJavaScript(js) { _, _ in DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: then) }
        }
        step("window.zsMark = 42; location.hash = 'part2'; 1") { [self] in
            state { [self] hash, y, same in
                check(frag() == "part2" && hash == "#part2" && y > 1000 && same && wv.isLoading == false && tab.fileReissuesForTest == before,
                      "location.hash in a local page scrolls to the anchor, same document (\(hash), y \(Int(y)), same \(same))")
                let shot = output.deletingPathExtension().appendingPathExtension("anchor.png")
                if let window = controller.window, WindowShot.write(window, to: shot) { print("openfile-test: wrote \(shot.path)") }
                step("document.getElementById('totop').click(); 1") { [self] in
                    state { [self] hash, y, same in
                        check(frag() == "top" && y < 200 && same && tab.fileReissuesForTest == before,
                              "a #fragment link in a local page scrolls back up, same document (\(hash), y \(Int(y)))")
                        step("history.back(); 1") { [self] in
                            state { [self] hash, y, same in
                                check(frag() == "part2" && y > 1000 && same && tab.fileReissuesForTest == before,
                                      "the page's own history.back() between its anchors works (\(hash), y \(Int(y)))")
                                controller.goBack(nil)
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [self] in
                                    state { [self] hash, _, same in
                                        check(wv.url?.lastPathComponent == "page.html" && wv.url?.fragment == nil && same && tab.fileReissuesForTest == before,
                                              "the user's Back to the entry without a fragment: same document, nothing reissued (\(hash), same \(same))")
                                        check(tab.fileFragmentJumpsForTest == jumps + 2, "two jumps let through, Back/Forward between anchors never asks (\(tab.fileFragmentJumpsForTest - jumps))")
                                        refusedAnchors(tab, before: before)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func refusedAnchors(_ tab: Tab, before: Int) {
        guard let wv = tab.liveWebView else { check(false, "the page tab is live"); return finish() }
        let jumps = tab.fileFragmentJumpsForTest
        wv.evaluateJavaScript("document.getElementById('self').click(); 1") { _, _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [self] in
                wv.evaluateJavaScript("window.zsMark === 42") { [self] r, _ in
                    check(r as? Bool == true && wv.url?.lastPathComponent == "page.html" && tab.fileReissuesForTest == before && tab.fileFragmentJumpsForTest == jumps,
                          "a link to the file itself without a fragment: refused, the page stays")
                    wv.evaluateJavaScript("document.getElementById('query').click(); 1") { _, _ in
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [self] in
                            wv.evaluateJavaScript("window.zsMark === 42") { [self] r, _ in
                                check(r as? Bool == true && wv.url?.query == nil && wv.url?.fragment == nil && tab.fileFragmentJumpsForTest == jumps,
                                      "the file with a query and an anchor: refused (\(wv.url?.absoluteString.components(separatedBy: "/").last ?? "nil"))")
                                crossDocumentBack(tab, before: before)
                            }
                        }
                    }
                }
            }
        }
    }

    /// The user's Reload at page.html#part2 makes a new document; Back to the #part2 entry before it is the same file but
    /// an earlier document, so WebKit asks as for any Back onto a file: it's
    /// reissued through Open File…'s own load (one-file grant), not let
    /// through as an anchor.
    private func crossDocumentBack(_ tab: Tab, before: Int) {
        guard let wv = tab.liveWebView else { check(false, "the page tab is live"); return finish() }
        wv.evaluateJavaScript("location.hash = 'part2'; 1") { [self] _, _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in
                controller.reload(nil)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [self] in
                    waitTitle("Local page") { [self] in
                        let stopped = tab.fileJumpLoadsStoppedForTest
                        check(tab.fileReissuesForTest == before + 1, "the user's Reload at an anchor: reissued (\(tab.fileReissuesForTest - before))")
                        wv.evaluateJavaScript("window.zsMark = 7; 1") { [self] _, _ in
                            controller.goBack(nil)
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [self] in
                                waitTitle("Local page") { [self] in
                                    wv.evaluateJavaScript("window.zsMark === 7") { [self] r, _ in
                                        let title = wv.title ?? ""
                                        check(tab.fileJumpLoadsStoppedForTest == stopped && tab.fileReissuesForTest == before + 2 && r as? Bool == false
                                              && readsNothing(title),
                                              "Back onto an earlier document of the same file: reissued with the one-file grant, not let through (\(tab.fileJumpLoadsStoppedForTest - stopped) stopped, \(tab.fileReissuesForTest - before) reissued, \(title))")
                                        pageHistory(tab, before: before + 2)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func userReload(_ tab: Tab, before: Int) {
        controller.reload(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in
            waitTitle("Local page") { [self] in
                check(tab.fileReissuesForTest == before + 1 && readsNothing(tab.liveWebView?.title ?? ""), "the user's Reload on a file: reissued the same way")
                tab.load(archive)
                waitTitle("Archive page") { [self] in
                    controller.reload(nil)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [self] in
                        waitTitle("Archive page") { [self] in
                            check(tab.liveWebView?.title == "Archive page" && tab.fileReissuesForTest == before + 2,
                                  "the archive reloaded still runs no script (\(tab.liveWebView?.title ?? "nil"))")
                            check(tab.committedURL?.isFileURL == true, "the archive's address is the file, not its saved page's (\(tab.committedURL?.absoluteString ?? "nil"))")
                            check(!HistoryManager.shared.history.entries.values.contains { $0.url.lowercased().hasPrefix("file") }, "still nothing in history")
                            finish()
                        }
                    }
                }
            }
        }
    }

    /// The page's probes (page.html) read none of the other files. A
    /// picture next to it may show ("png"): WebKit loads it even with read
    /// access to the one file, but the page can't read what's in it.
    private func readsNothing(_ title: String) -> Bool {
        guard let r = title.range(of: "read:") else { return false }
        let read = title[r.upperBound...].split(separator: ",").map(String.init)
        return !read.isEmpty && !read.contains { ["txt", "etc", "frame"].contains($0) }
    }

    private func finish() {
        print("openfile-test: \(failures == 0 ? "ALL PASS" : "\(failures) FAILED")")
        let code: Int32 = failures == 0 ? 0 : 1
        DispatchQueue.main.async { exit(code) }
    }
}
