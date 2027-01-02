import AppKit
import BrowserCore
import WebKit

/// View ▸ Hide Distracting Items / Show Hidden Items (`HiddenItems`).
///
/// The hidden items are one compiled content rule list (`css-display-none`
/// per site) added to every web view's content controller next to the
/// blocking lists, so the engine hides them before a page paints and the
/// page can't show them again. Rebuilt on each change (a few rules: ms).
///
/// Saved like zoom, in ~/Library/Application Support/ZeroBrowser/hidden.json
/// (0600), only while history is on; Clear History clears its range. A
/// private window uses the saved items but saves nothing: what you hide
/// there goes away with the page.
final class HiddenItemsManager {
    static let shared = HiddenItemsManager()
    static let identifier = "zerosoft-hidden-items"

    private(set) var items = HiddenItems()
    private(set) var ruleList: WKContentRuleList?
    private var file: URL?
    private var testMode = false
    private var customFile: URL?
    private var generation = 0
    private let io = DispatchQueue(label: "zerosoft.hidden.io", qos: .utility)
    /// Compiled into a folder of ours (0700, next to hidden.json), not
    /// WebKit's shared store; test runs into a throwaway one.
    private lazy var store: WKContentRuleListStore? = {
        let dir = testMode
            ? FileManager.default.temporaryDirectory.appendingPathComponent("zerosoft-hidden-\(UUID().uuidString)")
            : HistoryManager.defaultURL.deletingLastPathComponent().appendingPathComponent("HiddenItemsRules")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return WKContentRuleListStore(url: dir)
    }()
    private var waiting: [() -> Void] = []
    /// Called after each rebuild reached the web views (e2e).
    var onRulesChanged: (() -> Void)?

    static var defaultURL: URL {
        HistoryManager.defaultURL.deletingLastPathComponent().appendingPathComponent("hidden.json")
    }

    func configure(testMode: Bool, customFile: URL?) {
        self.testMode = testMode
        self.customFile = customFile
        let realFile = customFile == nil
        if testMode && realFile { file = nil; return }
        // Always rebuilt: with nothing to hide, a compiled list left in
        // WebKit's store from an earlier launch is removed.
        defer { rebuild() }
        guard HistoryManager.userWantsHistory else {
            file = nil
            if realFile { deleteFile(Self.defaultURL) }
            return
        }
        let url = customFile ?? Self.defaultURL
        file = url
        if let data = PrivateFile.read(url, maxBytes: HiddenItems.maxFileBytes), var h = HiddenItems.decode(data) {
            let before = h.sites.count
            h.expire(now: Date(), keepingDays: HistoryManager.keepDays)
            items = h
            if h.sites.count != before { save() }
        }
    }

    /// Settings ▸ "Keep browsing history" changed: off forgets everything
    /// (memory and file); on starts empty.
    func userChangedSaving() {
        if testMode && customFile == nil { return }
        let url = customFile ?? Self.defaultURL
        let on = HistoryManager.userWantsHistory
        if on, file != nil { return }
        items.removeAll()
        file = on ? url : nil
        deleteFile(url)
        rebuild()
    }

    // MARK: Changes

    func count(for url: URL?) -> Int { items.count(for: url) }

    /// A picked item in a normal window. Returns its selector when it was
    /// added.
    @discardableResult
    func hide(_ path: [HiddenItems.Step], on url: URL?) -> String? {
        guard let sel = items.hide(path, on: url, at: Date()) else { return nil }
        save(); rebuild()
        return sel
    }

    /// Undo while picking: the engine stops hiding that one item.
    func unhide(_ selector: String, on url: URL?, then: (() -> Void)? = nil) {
        guard items.unhide(selector, on: url, at: Date()) else { then?(); return }
        save(); rebuild(then: then)
    }

    func showAll(on url: URL?, then: (() -> Void)? = nil) {
        guard items.showAll(on: url) else { then?(); return }
        save(); rebuild(then: then)
    }

    func clear(since date: Date?) {
        if let date { items.removeChanges(since: date) } else { items.removeAll() }
        save(); rebuild()
    }

    func expire(now: Date) {
        guard items.expire(now: now, keepingDays: HistoryManager.keepDays) else { return }
        save(); rebuild()
    }

    func sitesOlder(thanDays days: Int, now: Date = Date()) -> Int {
        items.countChanged(before: History.cutoff(now: now, keepingDays: days))
    }

    /// A visit keeps the site's items from expiring.
    func pageCommitted(_ url: URL?, isPrivate: Bool) {
        guard !isPrivate, items.touch(url, at: Date()) else { return }
        save()
    }

    // MARK: Rules

    private static var liveControllers: [WKUserContentController] {
        let windows = (NSApp.delegate as? AppDelegate)?.windows ?? []
        return windows.flatMap(\.tabs).compactMap { $0.liveWebView?.configuration.userContentController }
    }

    /// Compiles the list again and swaps it into every open web view. An
    /// older compile that answers late is dropped.
    /// `then` runs once the web views have the result, even when a newer
    /// change replaced this one meanwhile.
    private func rebuild(then: (() -> Void)? = nil) {
        generation += 1
        let gen = generation
        if let then { waiting.append(then) }
        guard let store else { return swap(to: nil) }
        guard let json = items.rulesJSON() else {
            // The compiled list names the sites: it leaves the disk too
            // (Clear History, history off, the last item shown again).
            store.removeContentRuleList(forIdentifier: Self.identifier) { _ in }
            return swap(to: nil)
        }
        store.compileContentRuleList(forIdentifier: Self.identifier, encodedContentRuleList: json) { [weak self] list, error in
            guard let self, gen == self.generation else { return }
            guard let list else {
                // Keep what was there rather than showing every site's items.
                NSLog("zerosoft: hidden items didn't compile: \(error?.localizedDescription ?? "no list")")
                return self.swap(to: self.ruleList)
            }
            // History off: the list lives in memory only (the open file
            // stays usable); nothing naming the sites is left on disk.
            if self.file == nil { store.removeContentRuleList(forIdentifier: Self.identifier) { _ in } }
            self.swap(to: list)
        }
    }

    private func swap(to list: WKContentRuleList?) {
        let old = ruleList
        ruleList = list
        if old !== list {
            for c in Self.liveControllers {
                if let old { c.remove(old) }
                if let list { c.add(list) }
            }
        }
        let thens = waiting
        waiting = []
        for f in thens { f() }
        onRulesChanged?()
    }

    // MARK: Saving

    private func save() {
        guard let url = file else { return }
        items.fitFile()
        let snapshot = items
        io.async {
            if snapshot.isEmpty { try? FileManager.default.removeItem(at: url); return }
            do { try PrivateFile.write(try snapshot.encoded(), to: url) } catch {
                NSLog("zerosoft: hidden items save failed: \(error.localizedDescription)")
            }
        }
    }

    private func deleteFile(_ url: URL) { io.async { try? FileManager.default.removeItem(at: url) } }

    func flush() { io.sync {} }
}

/// Messages from hide.js. Registered only in the hide world, so page
/// scripts can't post to it; the path is still parsed as untrusted data.
final class HideMessageHandler: NSObject, WKScriptMessageHandler {
    weak var tab: Tab?
    init(tab: Tab) { self.tab = tab }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let tab, let wv = message.webView, wv === tab.liveWebView,
              tab.isHidingItems, let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        switch type {
        case "done":
            tab.isHidingItems = false
        case "hide":
            // One entry per pick the picker counted, so its Undo and ours
            // stay in step even when nothing was saved.
            guard let path = Self.parse(body["path"]) else { tab.pickedSelectors.append(nil); return }
            // A private window saves nothing: the item went from this page only.
            tab.pickedSelectors.append(tab.isPrivate ? nil : HiddenItemsManager.shared.hide(path, on: tab.committedURL))
            tab.onHiddenItem?(path)
        case "undo":
            // Only what this session added: the picker can't name a selector.
            guard let last = tab.pickedSelectors.popLast() else { return }
            if let sel = last { HiddenItemsManager.shared.unhide(sel, on: tab.committedURL) { [weak tab] in tab?.onUndoneItem?() } } else { tab.onUndoneItem?() }
        default: break
        }
    }

    static func parse(_ value: Any?) -> [HiddenItems.Step]? {
        guard let raw = value as? [[String: Any]], !raw.isEmpty, raw.count <= HiddenItems.maxSteps else { return nil }
        var steps: [HiddenItems.Step] = []
        for s in raw {
            guard let tag = s["tag"] as? String else { return nil }
            let id = s["id"] as? String
            let classes = (s["classes"] as? [Any])?.compactMap { $0 as? String } ?? []
            guard classes.count <= 64 else { return nil }
            let nth = (s["nth"] as? NSNumber)?.intValue
            steps.append(.init(tag: tag, id: id, classes: Array(classes.prefix(HiddenItems.maxClasses)), nth: nth))
        }
        return HiddenItems.selector(steps) == nil ? nil : steps
    }
}

extension Tab {
    static let hideWorld = WKContentWorld.world(name: "zerosoft-hide")

    static let hideJS: String = {
        guard let url = AppResources.url(forResource: "hide", withExtension: "js"),
              let js = try? String(contentsOf: url, encoding: .utf8) else { return "" }
        return js
    }()

    func hideCall(_ call: String, _ args: [String: Any] = [:], completion: @escaping (Any?) -> Void = { _ in }) {
        guard let wv = liveWebView, !Self.hideJS.isEmpty else { completion(nil); return }
        wv.callAsyncJavaScript(Self.hideJS + "\n" + call, arguments: args, in: nil, in: Self.hideWorld) { result in
            completion(try? result.get())
        }
    }
}

extension BrowserWindowController {
    static let hideBannerText = "Click the items you want to hide."

    /// The current tab can be picked from: a live web page with a site, not
    /// under Reader.
    var canHideItems: Bool {
        guard let tab = current, tab.liveWebView != nil, !isReaderShown else { return false }
        return HiddenItems.siteKey(tab.committedURL) != nil
    }

    var hiddenItemCount: Int { current.map { HiddenItemsManager.shared.count(for: $0.committedURL) } ?? 0 }

    @objc func toggleHidingItems(_ sender: Any?) {
        guard let tab = current else { return }
        if tab.isHidingItems {
            tab.isHidingItems = false
            tab.hideCall("zsHide.stop(false)")
            return
        }
        guard canHideItems, let wv = tab.liveWebView else { return NSSound.beep() }
        tab.isHidingItems = true
        window?.makeFirstResponder(wv) // Esc reaches the picker
        tab.hideCall("return zsHide.start(text, done, undo)", ["text": Self.hideBannerText + " Esc when done.", "done": "Done", "undo": "Undo"]) { [weak tab] ok in
            if (ok as? Bool) != true { tab?.isHidingItems = false }
        }
    }

    static let reloadItemIdentifier = NSUserInterfaceItemIdentifier("WKMenuItemIdentifierReload")
    static let hideItemsMenuIdentifier = NSUserInterfaceItemIdentifier("zsHideDistractingItems")

    /// Right-click on a page's background (WebKit's menu with Reload: no
    /// link, image or selection): Hide Distracting Items… after Reload, for
    /// the tab on screen only.
    func addHideItemsItem(to menu: NSMenu, webView: WKWebView, inMainFrame: Bool) {
        guard inMainFrame, webView === current?.liveWebView, current?.isHidingItems == false, canHideItems,
              let i = menu.items.firstIndex(where: { $0.identifier == Self.reloadItemIdentifier }),
              !menu.items.contains(where: { $0.identifier == Self.hideItemsMenuIdentifier }) else { return }
        let item = NSMenuItem(title: "Hide Distracting Items…", action: #selector(toggleHidingItems(_:)), keyEquivalent: "")
        item.target = self
        item.identifier = Self.hideItemsMenuIdentifier
        menu.insertItem(item, at: i + 1)
    }

    @objc func showHiddenItems(_ sender: Any?) {
        guard let tab = current, let url = tab.committedURL else { return }
        if tab.isHidingItems { toggleHidingItems(nil) }
        // The rules leave; the page reloads so what they hid comes back.
        HiddenItemsManager.shared.showAll(on: url) { [weak tab] in tab?.liveWebView?.reload() }
    }

    /// A new page: the picker went with the old one.
    func hiddenItemsPageCommitted(_ tab: Tab) {
        tab.isHidingItems = false
        HiddenItemsManager.shared.pageCommitted(tab.committedURL, isPrivate: tab.isPrivate)
    }

    func validateHiddenItems(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(toggleHidingItems(_:)) {
            let on = current?.isHidingItems ?? false
            item.title = on ? "Done Hiding Items" : "Hide Distracting Items…"
            return on || canHideItems
        }
        let n = hiddenItemCount
        item.title = n > 0 ? "Show \(n) Hidden Item\(n == 1 ? "" : "s")" : "Show Hidden Items"
        return n > 0 && !isReaderShown
    }
}
