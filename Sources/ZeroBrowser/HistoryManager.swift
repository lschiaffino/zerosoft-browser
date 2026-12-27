import AppKit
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
    /// Visits made before the file finished loading (replayed after).
    private var early: [(url: URL, title: String?, typed: Bool, at: Date)] = []
    private var pending: DispatchWorkItem?
    private var dirty = false

    static var defaultURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("ZeroBrowser", isDirectory: true).appendingPathComponent("history.json")
    }

    static var userWantsHistory: Bool {
        UserDefaults.standard.object(forKey: "saveHistory") as? Bool ?? true
    }

    /// `customFile`: `--history-file path` (tests). Test modes without one
    /// keep no history at all.
    func configure(testMode: Bool, customFile: URL?) {
        if let customFile { file = customFile }
        let realFile = customFile == nil
        if testMode && realFile { enabled = false; return }
        guard Self.userWantsHistory else {
            enabled = false
            if realFile { try? FileManager.default.removeItem(at: file) }
            return
        }
        enabled = true
        // Parsed off the main thread so a big history never delays launch.
        let url = file
        DispatchQueue.global(qos: .utility).async {
            let exists = FileManager.default.fileExists(atPath: url.path)
            let parsed = PrivateFile.read(url, maxBytes: History.maxFileBytes).flatMap { History.decode($0, now: Date()) }
            DispatchQueue.main.async { [weak self] in self?.finishLoading(parsed, fileExisted: exists) }
        }
    }

    private func finishLoading(_ parsed: History?, fileExisted: Bool) {
        if let parsed {
            history = parsed
        } else if fileExisted {
            // Corrupt, oversized or newer: keep it aside, don't overwrite it.
            let bad = file.deletingLastPathComponent().appendingPathComponent("history.bad.json")
            try? FileManager.default.removeItem(at: bad)
            try? FileManager.default.moveItem(at: file, to: bad)
            NSLog("zerosoft: history file unusable, moved to history.bad.json")
        }
        loaded = true
        for v in early { history.record(v.url, title: v.title, typed: v.typed, at: v.at) }
        if !early.isEmpty { early = []; changed() }
        NotificationCenter.default.post(name: Self.didChange, object: nil)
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
        let before = history.entries[History.key(url) ?? ""]?.title
        history.updateTitle(url, title: title)
        if history.entries[History.key(url) ?? ""]?.title != before { changed() }
    }

    // MARK: Forgetting

    func remove(url: String) {
        history.remove(url: url)
        changed(saveNow: true)
    }

    /// nil = everything.
    func clear(since date: Date?) {
        early = []
        if let date { history.removeVisits(since: date) } else { history.removeAll() }
        changed(saveNow: true)
    }

    // MARK: Saving

    private func changed(saveNow: Bool = false) {
        dirty = true
        if saveNow { self.saveNow(); return }
        guard pending == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.pending = nil
            self?.saveNow()
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: work)
    }

    func saveNow() {
        pending?.cancel(); pending = nil
        guard enabled, loaded, dirty else { return }
        dirty = false
        if history.isEmpty { try? FileManager.default.removeItem(at: file); return }
        do {
            try PrivateFile.write(try history.encoded(), to: file)
        } catch {
            NSLog("zerosoft: history save failed: \(error.localizedDescription)")
        }
    }
}

/// History menu: the most recent pages, and Clear History… (Safari's ranges).
final class HistoryMenu: NSObject, NSMenuDelegate {
    static let shared = HistoryMenu()
    static let recentCount = 15
    private var fixedItems = 0

    func build() -> NSMenu {
        let menu = NSMenu(title: "History")
        menu.addItem(withTitle: "Back", action: #selector(BrowserWindowController.goBack(_:)), keyEquivalent: "[")
        menu.addItem(withTitle: "Forward", action: #selector(BrowserWindowController.goForward(_:)), keyEquivalent: "]")
        menu.addItem(.separator())
        let clear = NSMenuItem(title: "Clear History…", action: #selector(clearHistory(_:)), keyEquivalent: "")
        clear.target = self
        menu.addItem(clear)
        menu.addItem(.separator())
        fixedItems = menu.items.count
        menu.delegate = self
        return menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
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
            item.toolTip = e.url
            item.image = NSImage(systemSymbolName: "clock", accessibilityDescription: nil)
            menu.addItem(item)
        }
    }

    @objc func openEntry(_ sender: NSMenuItem) {
        guard let s = sender.representedObject as? String, let url = URL(string: s) else { return }
        if let wc = NSApp.keyWindow?.windowController as? BrowserWindowController ?? NSApp.mainWindow?.windowController as? BrowserWindowController {
            wc.open(url, typed: true)
        }
    }

    @objc func clearHistory(_ sender: Any?) {
        let alert = NSAlert()
        alert.messageText = "Clear History"
        alert.informativeText = "Removes the pages you visited from this Mac's history and address bar suggestions. Open tabs, cookies and website data are not affected."
        let range = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 220, height: 26), pullsDown: false)
        range.addItems(withTitles: ["the last hour", "today", "today and yesterday", "all history"])
        range.selectItem(at: 3)
        alert.accessoryView = range
        alert.addButton(withTitle: "Clear History")
        alert.addButton(withTitle: "Cancel")
        let apply = { (response: NSApplication.ModalResponse) in
            guard response == .alertFirstButtonReturn else { return }
            HistoryManager.shared.clear(since: Self.start(ofRange: range.indexOfSelectedItem, now: Date()))
        }
        if let window = NSApp.keyWindow ?? NSApp.mainWindow {
            alert.beginSheetModal(for: window, completionHandler: apply)
        } else {
            apply(alert.runModal())
        }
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
