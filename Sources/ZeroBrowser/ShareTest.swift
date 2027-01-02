import AppKit
import BrowserCore
import WebKit

/// `ZeroBrowser --share-test out.png http://127.0.0.1:PORT/index.html`
/// (serve Tests/PrintPages). Checks File ▸ Share… and the share button:
/// greyed out / hidden on the start page and with a sheet up, the one item
/// handed to the share menu (the page's address, no tracking IDs a script
/// put in it with replaceState, the other parameters kept), the page on
/// screen rather than a load in flight, and the real share menu opening
/// from the button. The item carries its own link preview (the page's
/// title cleaned, a plain globe), and while the menu is open nothing else
/// reaches the test server: the system never loads the page itself to draw
/// one. Prints PASS/FAIL per check, exits 0 only if all pass.
final class ShareTest {
    let controller: BrowserWindowController
    let output: URL
    let page: URL
    private var failures = 0
    private var handed: [Any]?
    /// The preview handed with the last share().
    private var preview: NSPreviewRepresentingActivityItem?

    init(controller: BrowserWindowController, output: URL, page: URL) {
        self.controller = controller
        self.output = output
        var c = URLComponents(url: TestPages.fresh(page), resolvingAgainstBaseURL: false)!
        c.queryItems = [URLQueryItem(name: "id", value: "7")] + (c.queryItems ?? [])
        self.page = c.url!
    }

    private func check(_ ok: Bool, _ name: String) {
        print("share-test: \(ok ? "PASS" : "FAIL") \(name)")
        if !ok { failures += 1 }
    }

    private var fileMenu: NSMenu? { NSApp.mainMenu?.items.first { $0.submenu?.title == "File" }?.submenu }
    private var canShare: Bool { fileMenu?.items.first { $0.title == "Share…" }.map { controller.validateMenuItem($0) } ?? false }

    /// Runs File ▸ Share… with the picker held back; the URL it would have got.
    private func share() -> URL? {
        handed = nil
        controller.sharePickerForTest = { [weak self] items in self?.handed = items; return true }
        controller.sharePage(nil)
        controller.sharePickerForTest = nil
        preview = nil
        guard let items = handed, items.count == 1,
              let item = items.first as? NSPreviewRepresentingActivityItem else { return nil }
        preview = item
        return item.item as? URL
    }

    private func query(_ url: URL?) -> [String] {
        (url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems ?? []).map(\.name)
    }

    func run() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in
            print("share-test: FAIL timed out"); self?.failures += 1; self?.finish()
        }
        let item = fileMenu?.items.first { $0.title == "Share…" }
        check(item != nil, "File ▸ Share… exists")
        check(!canShare, "greyed out on the start page")
        check(controller.shareButton.isHidden, "no share button on the start page")
        check(share() == nil, "nothing handed over on the start page")
        controller.onFinishLoad = { [weak self] _ in
            self?.controller.onFinishLoad = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self?.loaded() }
        }
        controller.open(page, typed: true)
    }

    private func loaded() {
        check(canShare, "enabled on a loaded page")
        check(!controller.shareButton.isHidden, "share button shown on a web page")
        check(controller.shareButton.toolTip == "Share", "tool tip is plain Share for a clean address")
        let url = share()
        check(url != nil && url == controller.current?.committedURL, "hands over the page's address, as the only item")
        // The page's title is "Invoice \u{202E}fdp.app" (a bidi override).
        let title = preview?.title ?? ""
        check(title.hasPrefix("Invoice") && title.contains("fdp.app") && !title.unicodeScalars.contains { $0.value == 0x202E },
              "the preview's title is the page's, without its bidi override (\(title.debugDescription))")
        check(preview?.iconProvider != nil, "the preview has its own icon (the globe)")
        // A script adds tracking IDs to the address on screen (as share
        // and ad scripts do with replaceState).
        controller.current?.liveWebView?.evaluateJavaScript("history.replaceState(null, '', location.href + '&fbclid=abc123&gclid=zz&utm_source=news'); location.href") { [self] result, _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in
                check((result as? String)?.contains("fbclid=abc123") == true, "the page's address now has fbclid")
                let shared = share()
                let names = query(shared)
                check(!names.contains("fbclid") && !names.contains("gclid"), "shared link has no fbclid / gclid")
                check(names.contains("id") && names.contains("run") && names.contains("utm_source"), "other parameters kept (\(names))")
                check(shared?.host == page.host && shared?.path == page.path, "same page")
                check(controller.shareButton.toolTip?.contains("cleaned") == true, "tool tip says the link is cleaned")
                sheetUp()
            }
        }
    }

    private func sheetUp() {
        guard let window = controller.window else { check(false, "window"); return finish() }
        let alert = NSAlert()
        alert.messageText = "A sheet"
        alert.beginSheetModal(for: window) { _ in }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in
            check(!canShare, "greyed out with a sheet up")
            check(!controller.shareButton.isEnabled && !controller.shareButton.isHidden, "share button greyed out under the sheet")
            check(share() == nil, "nothing handed over with a sheet up")
            window.endSheet(alert.window)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in
                check(canShare, "enabled again after the sheet")
                check(controller.shareButton.isEnabled, "share button enabled again after the sheet")
                // A crashed page (as SaveTest and PrintTest fake one): greyed out, then back.
                if let tab = controller.current {
                    tab.crashNotice = .stopped
                    controller.syncCrashPanel()
                    check(!canShare && !controller.shareButton.isEnabled, "greyed out on a crashed tab")
                    tab.crashNotice = nil
                    controller.syncCrashPanel()
                    check(canShare && controller.shareButton.isEnabled, "enabled again once the page is back")
                }
                inFlight()
            }
        }
    }

    /// A new load in flight: the page still on screen is what's shared.
    private func inFlight() {
        let before = controller.current?.committedURL
        let next = URL(string: "notes.txt", relativeTo: page)!.absoluteURL
        controller.current?.liveWebView?.load(URLRequest(url: next))
        let wv = controller.current?.liveWebView
        let shared = share()
        if wv?.isLoading == true {
            check(shared == before.flatMap { PageShare.address(for: $0) } && shared?.path != next.path, "a load in flight: shares the page on screen")
            // The page on screen's title, or its host: never the next page's.
            let t = preview?.title ?? "nil"
            check(t == "Invoice fdp.app" || t == page.host, "a load in flight: the preview's title is the page on screen's or its host (\(t))")
        } else {
            check(false, "the load was in flight when checked")
        }
        controller.onFinishLoad = { [weak self] _ in
            self?.controller.onFinishLoad = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self?.realMenu() }
        }
    }

    /// The real share menu from the button (the window is drawn into the run
    /// folder first); the app exits with it open (the menu's tracking loop still runs our blocks).
    private func realMenu() {
        check(share()?.lastPathComponent == "notes.txt", "after the load: shares the new page")
        guard let window = controller.window else { check(false, "window"); return finish() }
        if WindowShot.write(window, to: output) { print("share-test: wrote \(output.path)") }
        let before = Set(NSApp.windows.map { ObjectIdentifier($0) })
        // Control first: the server's list works (a GET made now shows up).
        fetchAll(["/seen?clear", "/notes.txt?control", "/seen", "/seen?clear"]) { [self] answers in
            check(answers.allSatisfy(\.ok) && answers[2].text.contains("/notes.txt?control"), "control: the server lists what reaches it")
            openMenu(before)
        }
    }

    /// What reaches the server once the menu is open: nothing (with a bare
    /// URL, the system fetched the page, its apple-touch-icons and favicon.ico).
    private func openMenu(_ before: Set<ObjectIdentifier>) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [self] in
            let menus = NSApp.windows.filter { !before.contains(ObjectIdentifier($0)) && $0.isVisible }
            check(menus.contains { String(describing: type(of: $0)).contains("Popover") }, "it's the system share popover")
            // Its content draws in another process (it caches as a blank
            // gradient), and a screen grab needs screen recording: not drawn.
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [self] in
            fetch("/seen") { [self] answer in
                let paths = answer.text.split(separator: "\n").filter { !$0.isEmpty && !$0.hasPrefix("/seen") }
                check(answer.ok && paths.isEmpty, "the share menu loaded nothing from the site itself (\(paths))")
                finish()
            }
        }
        controller.sharePage(controller.shareButton)
    }

    /// A GET to the test server from outside the browser; ok is a 200 answer.
    private func fetch(_ path: String, then: @escaping ((ok: Bool, text: String)) -> Void) {
        var req = URLRequest(url: URL(string: path, relativeTo: page)!.absoluteURL)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        URLSession.shared.dataTask(with: req) { data, response, error in
            let ok = error == nil && (response as? HTTPURLResponse)?.statusCode == 200
            let text = data.map { String(decoding: $0, as: UTF8.self) } ?? ""
            DispatchQueue.main.async { then((ok, text)) }
        }.resume()
    }

    /// GETs one after another; the answers in order.
    private func fetchAll(_ paths: [String], _ done: [(ok: Bool, text: String)] = [], then: @escaping ([(ok: Bool, text: String)]) -> Void) {
        guard let first = paths.first else { return then(done) }
        fetch(first) { [self] answer in fetchAll(Array(paths.dropFirst()), done + [answer], then: then) }
    }

    private func finish() {
        print("share-test: \(failures == 0 ? "ALL PASS" : "\(failures) FAILED")")
        let code: Int32 = failures == 0 ? 0 : 1
        DispatchQueue.main.async { exit(code) }
    }
}
