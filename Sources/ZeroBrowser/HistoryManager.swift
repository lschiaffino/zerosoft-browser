import AppKit
import WebKit
import BrowserCore

/// Local browsing history (address bar suggestions, History menu).
///
/// Lives in ~/Library/Application Support/ZeroBrowser/history.json (0600),
/// never on the network: suggestions are computed here, so typing in the
/// address bar sends nothing until Return. Test modes never touch the real
/// file. `defaults write ZeroBrowser saveHistory -bool false` turns it off
/// and deletes the file.
final class HistoryManager {
    static let shared = HistoryManager()
    static let didChange = Notification.Name("ZeroHistoryDidChange")

    private(set) var history = History()
    private(set) var enabled = false
    private var file = HistoryManager.defaultURL
    private var loaded = false
    /// Run once the file has loaded and early visits are replayed.
    private var onLoaded: [() -> Void] = []
    /// Visits made before the file finished loading (replayed after).
    private var early: [(url: URL, title: String?, typed: Bool, at: Date)] = []
    /// A Clear History issued before the file finished loading: applied to
    /// what loads (nil date = everything), so cleared pages don't come back.
    private var clearedBeforeLoad: Date??
    private var pending: DispatchWorkItem?
    private var dirty = false
    /// Encoding and the fsynced write run here, off the main thread, in order.
    private let io = DispatchQueue(label: "zerosoft.history.io", qos: .utility)

    static var defaultURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("ZeroBrowser", isDirectory: true).appendingPathComponent("history.json")
    }

    static var userWantsHistory: Bool { BrowserSettings.isOn(.saveHistory, in: AppSettings.defaults) }
    /// Settings ▸ "Remove history items": days a page is kept.
    static var keepDays: Int { BrowserSettings.historyDays(in: AppSettings.defaults) }
    /// How often old pages are removed while the app runs: "after one day"
    /// is at most this late.
    static let expiryInterval: TimeInterval = 3600
    private(set) var expiryTimer: Timer?

    private var testMode = false
    private var usesRealFile = true
    /// Bumped when saving is turned off: a file read still in flight is dropped.
    private var generation = 0

    private var badFile: URL { file.deletingLastPathComponent().appendingPathComponent("history.bad.json") }

    /// `customFile`: `--history-file path` (tests). Test modes without one
    /// keep no history at all.
    func configure(testMode: Bool, customFile: URL?) {
        if let customFile { file = customFile }
        let realFile = customFile == nil
        self.testMode = testMode
        usesRealFile = realFile
        if testMode && realFile { enabled = false; return }
        guard Self.userWantsHistory else {
            enabled = false
            if realFile { deleteFiles() }
            return
        }
        enabled = true
        startExpiryTimer()
        // Parsed off the main thread so a big history never delays launch.
        let url = file, gen = generation, days = Self.keepDays
        io.async {
            let exists = FileManager.default.fileExists(atPath: url.path)
            let parsed = PrivateFile.read(url, maxBytes: History.maxFileBytes).flatMap { History.decode($0, now: Date(), keepingDays: days) }
            DispatchQueue.main.async { [weak self] in
                guard let self, gen == self.generation, self.enabled else { return }
                self.finishLoading(parsed, fileExisted: exists)
            }
        }
    }

    /// Settings ▸ "Keep browsing history": applies now. Off empties history
    /// in memory and deletes the file (and set-aside copies); on starts a
    /// new, empty history. A test without its own file never touches the
    /// real one.
    func userChangedSaving() {
        if testMode && usesRealFile { return }
        if Self.userWantsHistory {
            guard !enabled else { return }
            loaded = false
            history = History()
            configure(testMode: testMode, customFile: usesRealFile ? nil : file)
        } else {
            guard enabled else { return }
            pending?.cancel(); pending = nil
            expiryTimer?.invalidate(); expiryTimer = nil
            generation += 1
            enabled = false
            loaded = false
            dirty = false
            early = []
            clearedBeforeLoad = nil
            history = History()
            deleteFiles()
            NotificationCenter.default.post(name: Self.didChange, object: nil)
            // Waiters see history off (and empty) rather than waiting forever.
            let waiting = onLoaded
            onLoaded = []
            waiting.forEach { $0() }
        }
    }

    private func finishLoading(_ parsed: History?, fileExisted: Bool) {
        if let parsed {
            history = parsed
        } else if fileExisted {
            // Corrupt, oversized or newer: kept aside for inspection; an
            // earlier set-aside copy is not overwritten.
            let aside = FileManager.default.fileExists(atPath: badFile.path)
                ? file.deletingLastPathComponent().appendingPathComponent("history.bad-\(Int(Date().timeIntervalSince1970)).json")
                : badFile
            try? FileManager.default.moveItem(at: file, to: aside)
            NSLog("zerosoft: history file unusable, moved to \(aside.lastPathComponent)")
        }
        loaded = true
        deleteSetAsideCopies(lastSavedBefore: History.cutoff(now: Date(), keepingDays: Self.keepDays))
        if let cleared = clearedBeforeLoad {
            clearedBeforeLoad = nil
            apply(clear: cleared)
            dirty = true
        }
        for v in early { history.record(v.url, title: v.title, typed: v.typed, at: v.at) }
        // The period may have been shortened while the file was read.
        if history.prune(now: Date(), keepingDays: Self.keepDays) { dirty = true }
        if dirty || !early.isEmpty { early = []; changed() }
        NotificationCenter.default.post(name: Self.didChange, object: nil)
        let waiting = onLoaded
        onLoaded = []
        waiting.forEach { $0() }
    }

    /// Calls `f` once `history` holds the file plus every visit made so far:
    /// right away if it already does (or history is off). Until then visits
    /// wait in `early` and `history` is empty — under load the file read
    /// can take seconds, which is what made `--private-test` flaky.
    func whenLoaded(_ f: @escaping () -> Void) {
        if loaded || !enabled { f() } else { onLoaded.append(f) }
    }

    // MARK: Recording

    func recordVisit(_ url: URL?, title: String?, typed: Bool) {
        guard enabled, let url else { return }
        guard loaded else { early.append((url, title, typed, Date())); return }
        if history.record(url, title: title, typed: typed, at: Date()) { changed() }
    }

    func updateTitle(_ url: URL?, title: String?) {
        guard enabled, let url, let title, !title.isEmpty else { return }
        guard loaded else {
            if let i = early.lastIndex(where: { $0.url == url }) { early[i].title = title }
            return
        }
        guard let key = History.key(url), let before = history.entries[key] else { return }
        history.updateTitle(url, title: title)
        if history.entries[key]?.title != before.title { changed() }
    }

    /// Test aid: a visit recorded at `date` (an old one, to expire).
    func recordForTest(_ url: URL, at date: Date) {
        guard enabled, loaded, history.record(url, title: nil, typed: false, at: date) else { return }
        changed()
    }

    // MARK: Expiring

    private func startExpiryTimer() {
        guard expiryTimer == nil else { return }
        let t = Timer(timeInterval: Self.expiryInterval, repeats: true) { _ in
            HistoryManager.shared.expireOld(now: Date())
        }
        t.tolerance = 60
        RunLoop.main.add(t, forMode: .common)
        expiryTimer = t
    }

    /// Pages a period of `days` would remove now (the Settings question).
    func pagesOlder(thanDays days: Int, now: Date = Date()) -> Int {
        guard enabled, loaded else { return 0 }
        return history.countVisited(before: History.cutoff(now: now, keepingDays: days))
    }

    /// Removes pages (and per-site zoom) older than the period: hourly, and
    /// right away when the setting changes. Saved at once, so the removed
    /// pages leave the disk too.
    func expireOld(now: Date) {
        ZoomManager.shared.expire(now: now)
        HiddenItemsManager.shared.expire(now: now)
        guard enabled else { return }
        deleteSetAsideCopies(lastSavedBefore: History.cutoff(now: now, keepingDays: Self.keepDays))
        guard loaded else { return }
        if history.prune(now: now, keepingDays: Self.keepDays) {
            changed(saveNow: true)
            NotificationCenter.default.post(name: Self.didChange, object: nil)
        }
    }

    // MARK: Forgetting

    func remove(url: String) { remove(urls: [url]) }

    /// Show All History's ⌫ on many pages: one pass over history and one save.
    func remove(urls: [String]) {
        guard !urls.isEmpty else { return }
        for u in urls { history.remove(url: u) }
        // The last page of a site forgotten: its zoom goes too.
        let gone = Set(urls.compactMap { SiteZoom.siteKey(URL(string: $0)) })
        if !gone.isEmpty {
            let kept = Set(history.entries.values.compactMap { SiteZoom.siteKey(URL(string: $0.url)) })
            for u in urls {
                if let key = SiteZoom.siteKey(URL(string: u)), !kept.contains(key) { ZoomManager.shared.forget(site: URL(string: u)) }
            }
        }
        changed(saveNow: true)
    }

    /// nil = everything.
    func clear(since date: Date?) {
        // Which sites you zoomed is history too.
        ZoomManager.shared.clear(since: date)
        HiddenItemsManager.shared.clear(since: date)
        // History off (or a test mode without its own file): nothing on disk
        // is ours to delete. Without this, a test's Clear History deleted the
        // real history.json, which `file` still points at.
        guard enabled else { return }
        if let date { early.removeAll { $0.at >= date } } else { early = [] }
        if !loaded {
            // Merge with an earlier pending clear: the wider one wins.
            switch (clearedBeforeLoad, date) {
            case (nil, _): clearedBeforeLoad = .some(date)
            case (.some(let old)?, let new?): clearedBeforeLoad = .some(min(old, new))
            default: clearedBeforeLoad = .some(nil)
            }
            if date == nil { deleteFiles() }
            return
        }
        apply(clear: date)
        changed(saveNow: true)
    }

    private func apply(clear date: Date?) {
        if let date {
            history.removeVisits(since: date)
        } else {
            history.removeAll()
            // Set-aside copies of an unreadable file are history too.
            deleteSetAsideCopies()
        }
    }

    /// Set-aside copies (unreadable files) hold history too. A copy keeps
    /// its file's last save as its date, so nothing in one saved before the
    /// cutoff is newer than it: such copies go with the period.
    private func deleteSetAsideCopies(lastSavedBefore cutoff: Date) {
        let dir = file.deletingLastPathComponent()
        io.async {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
            for n in names where n.hasPrefix("history.bad") && n.hasSuffix(".json") {
                let u = dir.appendingPathComponent(n)
                let saved = (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                if let saved, saved >= cutoff { continue }
                try? FileManager.default.removeItem(at: u)
            }
        }
    }

    private func deleteSetAsideCopies() {
        let dir = file.deletingLastPathComponent()
        io.async {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
            for n in names where n.hasPrefix("history.bad") && n.hasSuffix(".json") {
                try? FileManager.default.removeItem(at: dir.appendingPathComponent(n))
            }
        }
    }

    private func deleteFiles() {
        let f = file
        io.async { try? FileManager.default.removeItem(at: f) }
        deleteSetAsideCopies()
    }

    // MARK: Saving

    private func changed(saveNow: Bool = false) {
        dirty = true
        // Show All History follows visits, deletions and clears.
        NotificationCenter.default.post(name: Self.didChange, object: nil)
        if saveNow { self.saveNow(); return }
        guard pending == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.pending = nil
            self?.saveNow()
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: work)
    }

    /// Writes in the background; `wait` (app quit) blocks until it is on disk.
    func saveNow(wait: Bool = false) {
        pending?.cancel(); pending = nil
        if enabled, loaded, dirty {
            dirty = false
            // Trimmed in memory too, so each save doesn't re-trim the same
            // pages; never writes a page older than the period.
            history.prune(now: Date(), keepingDays: Self.keepDays)
            history.trimToFileLimit()
            let snapshot = history, url = file // a value copy: safe to hand off
            io.async {
                if snapshot.isEmpty { try? FileManager.default.removeItem(at: url); return }
                do {
                    try PrivateFile.write(try snapshot.encodedForFile(), to: url)
                } catch {
                    NSLog("zerosoft: history save failed: \(error.localizedDescription)")
                }
            }
        }
        if wait { io.sync {} }
    }
}

/// History menu: the most recent pages, and Clear History… (Safari's ranges).
final class HistoryMenu: NSObject, NSMenuDelegate {
    static let shared = HistoryMenu()
    static let recentCount = 15
    private var fixedItems = 0
    /// History ▸ Recently Closed, filled when it opens (ReopenWindow.swift).
    let recentlyClosedMenu = NSMenu(title: "Recently Closed")

    func build() -> NSMenu {
        let menu = NSMenu(title: "History")
        menu.addItem(withTitle: "Back", action: #selector(BrowserWindowController.goBack(_:)), keyEquivalent: "[")
        menu.addItem(withTitle: "Forward", action: #selector(BrowserWindowController.goForward(_:)), keyEquivalent: "]")
        menu.addItem(.separator())
        // ⌘Y, as in Safari: every page kept, by day, with search.
        let all = NSMenuItem(title: "Show All History", action: #selector(showAllHistory(_:)), keyEquivalent: "y")
        all.target = self
        menu.addItem(all)
        menu.addItem(.separator())
        // As in Safari; ⇧⌘T does the same when a window closed last.
        menu.addItem(withTitle: "Reopen Last Closed Window", action: #selector(AppDelegate.reopenClosedWindow(_:)), keyEquivalent: "")
        // As in Safari: pick any closed tab or window, not only the last.
        let recent = NSMenuItem(title: "Recently Closed", action: nil, keyEquivalent: "")
        recentlyClosedMenu.delegate = self
        clearRecentlyClosed()
        recent.submenu = recentlyClosedMenu
        menu.addItem(recent)
        menu.addItem(.separator())
        let clear = NSMenuItem(title: "Clear History…", action: #selector(clearHistory(_:)), keyEquivalent: "")
        clear.target = self
        menu.addItem(clear)
        menu.addItem(.separator())
        fixedItems = menu.items.count
        menu.delegate = self
        return menu
    }

    /// Filled only when the menu actually opens (menuNeedsUpdate also runs
    /// on every key equivalent lookup, e.g. each ⌘[).
    func menuWillOpen(_ menu: NSMenu) {
        if menu === recentlyClosedMenu { return fillRecentlyClosed() }
        while menu.items.count > fixedItems { menu.removeItem(at: fixedItems) }
        let mgr = HistoryManager.shared
        guard mgr.enabled else {
            let off = NSMenuItem(title: "History Is Off", action: nil, keyEquivalent: "")
            off.isEnabled = false
            menu.addItem(off)
            return
        }
        let recent = mgr.history.recent(limit: Self.recentCount)
        if recent.isEmpty {
            let none = NSMenuItem(title: "No History", action: nil, keyEquivalent: "")
            none.isEnabled = false
            menu.addItem(none)
        }
        for e in recent {
            let title = (e.title?.isEmpty == false ? e.title! : e.display)
            let item = NSMenuItem(title: String(title.prefix(60)), action: #selector(openEntry(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = e.url
            item.toolTip = URL(string: e.url).map(HostDisplay.displayString) ?? e.url
            item.image = NSImage(systemSymbolName: "clock", accessibilityDescription: nil)
            menu.addItem(item)
        }
    }

    @objc func showAllHistory(_ sender: Any?) { HistoryWindowController.shared.show() }

    @objc func openEntry(_ sender: NSMenuItem) {
        guard let s = sender.representedObject as? String, let url = URL(string: s) else { return }
        if let wc = NSApp.keyWindow?.windowController as? BrowserWindowController ?? NSApp.mainWindow?.windowController as? BrowserWindowController {
            wc.open(url, typed: true)
        }
    }

    @objc func clearHistory(_ sender: Any?) {
        let alert = NSAlert()
        alert.messageText = "Clear History"
        alert.informativeText = "Removes the pages you visited from this Mac's history and address bar suggestions, and the zoom you set on those sites. Open tabs are not affected, and you stay signed in to sites unless you also clear their data."
        let range = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 220, height: 26), pullsDown: false)
        range.addItems(withTitles: ["the last hour", "today", "today and yesterday", "all history"])
        range.selectItem(at: 3)
        // Off by default: clearing history never signs you out by surprise
        // (Safari's Clear History always does, unless you hold ⌥).
        // From a private window, say whose data it is: the normal windows'
        // (a private window's own data goes when it closes).
        let fromPrivate = (BrowserWindowController.front?.isPrivate) == true
        let title = fromPrivate ? "Also clear normal windows' cookies and website data"
                                : "Also clear cookies and website data"
        let clearButton = alert.addButton(withTitle: "Clear History")
        alert.addButton(withTitle: "Cancel")
        let data = ActionButton(title: title) {}
        data.setButtonType(.switch)
        data.bezelStyle = .regularSquare
        data.controlSize = .regular
        data.state = .off
        data.setAccessibilityIdentifier("clearWebsiteData")
        // Checked, the action signs you out: the button says it's destructive.
        data.onPress { [weak data, weak clearButton] in clearButton?.hasDestructiveAction = data?.state == .on }
        let note = NSTextField(labelWithString: "Signs you out of the sites it clears.")
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        note.textColor = .secondaryLabelColor
        let indented = NSStackView(views: [note])
        indented.edgeInsets = NSEdgeInsets(top: 0, left: 20, bottom: 0, right: 0)
        let box = NSStackView(views: [range, data, indented])
        box.orientation = .vertical
        box.alignment = .leading
        box.spacing = 6
        box.setCustomSpacing(10, after: range)
        box.frame = NSRect(x: 0, y: 0, width: 340, height: 78)
        alert.accessoryView = box
        alertForTest = alert
        let apply = { [weak self] (response: NSApplication.ModalResponse) in
            self?.alertForTest = nil
            guard response == .alertFirstButtonReturn else { return }
            Self.clear(since: Self.start(ofRange: range.indexOfSelectedItem, now: Date()), websiteData: data.state == .on)
        }
        // A browser window even when the app isn't active (a sheet, not an
        // app-modal alert that blocks every window).
        if let window = NSApp.keyWindow ?? NSApp.mainWindow ?? BrowserWindowController.front?.window {
            alert.beginSheetModal(for: window, completionHandler: apply)
        } else {
            apply(alert.runModal())
        }
    }

    /// Test aid: the Clear History question on screen.
    var alertForTest: NSAlert?
    /// The store whose data Clear History may also clear: the normal
    /// windows' one. Private windows keep theirs only while open. Tests point
    /// it at a throwaway store.
    static var websiteDataStore: () -> WKWebsiteDataStore = { .default() }

    /// What "Clear History" does once confirmed.
    static func clear(since date: Date?, websiteData: Bool, completion: @escaping () -> Void = {}) {
        HistoryManager.shared.clear(since: date)
        // Closed windows keep each tab's back/forward list: any clear forgets them all.
        (NSApp.delegate as? AppDelegate)?.forgetClosedWindows()
        guard websiteData else { completion(); return }
        SiteDataManager.clear(since: date, in: websiteDataStore(), completion: completion)
    }

    /// 0 last hour, 1 today, 2 today and yesterday, else nil (all).
    static func start(ofRange index: Int, now: Date) -> Date? {
        let cal = Calendar.current
        switch index {
        case 0: return now.addingTimeInterval(-3600)
        case 1: return cal.startOfDay(for: now)
        case 2: return cal.date(byAdding: .day, value: -1, to: cal.startOfDay(for: now))
        default: return nil
        }
    }
}
