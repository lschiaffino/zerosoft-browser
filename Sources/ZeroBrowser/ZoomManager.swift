import AppKit
import BrowserCore
import WebKit

/// Page zoom (⌘+ / ⌘− / ⌘0, View menu, the percentage in the address bar).
///
/// Remembered per site in ~/Library/Application Support/ZeroBrowser/zoom.json
/// (0600), only while history is on: which sites you zoomed is browsing
/// history, so Clear History clears it too (same range) and
/// `saveHistory false` keeps it in memory only and deletes the file. Pages
/// without a site (start page, file:) zoom for that tab only. Test modes
/// never touch the real file.
///
/// Private windows start from a copy of these settings and keep their own
/// changes in memory (`BrowserWindowController.privateZoom`): never written,
/// never seen by other windows, gone when the window closes.
final class ZoomManager {
    static let shared = ZoomManager()
    static let didChange = Notification.Name("ZeroZoomDidChange")

    private(set) var zoom = SiteZoom()
    /// Where settings are written; nil = memory only.
    private var file: URL?
    private var pending: DispatchWorkItem?
    private let io = DispatchQueue(label: "zerosoft.zoom.io", qos: .utility)

    static var defaultURL: URL {
        HistoryManager.defaultURL.deletingLastPathComponent().appendingPathComponent("zoom.json")
    }

    /// The file is small (≤ 512 KB, ~100 bytes a site): read at launch so
    /// the first page already opens at its zoom.
    private var testMode = false
    private var customFile: URL?

    func configure(testMode: Bool, customFile: URL?) {
        let realFile = customFile == nil
        self.testMode = testMode
        self.customFile = customFile
        if testMode && realFile { file = nil; return }
        guard HistoryManager.userWantsHistory else {
            file = nil
            if realFile { deleteFile(Self.defaultURL) }
            return
        }
        let url = customFile ?? Self.defaultURL
        file = url
        // Unreadable or corrupt: start empty; the next change replaces it.
        if let data = PrivateFile.read(url, maxBytes: SiteZoom.maxFileBytes), var z = SiteZoom.decode(data) {
            let before = z.sites.count
            z.expire(now: Date(), keepingDays: HistoryManager.keepDays)
            zoom = z
            if z.sites.count != before { save() }
        }
    }

    /// Settings ▸ "Keep browsing history". Off forgets every site's zoom
    /// (memory, private windows' copies, the file) and open tabs go back to
    /// 100%; later zooms stay in memory only. On starts empty, so zooms made
    /// while history was off are never written.
    func userChangedSaving() {
        if testMode && customFile == nil { return }
        let url = customFile ?? Self.defaultURL
        let on = HistoryManager.userWantsHistory
        if on, file != nil { return }
        pending?.cancel(); pending = nil
        zoom.removeAll()
        for w in Self.appWindows where w.privateZoom != nil { w.privateZoom?.removeAll() }
        file = on ? url : nil
        deleteFile(url)
        applyToAllTabs()
    }

    // MARK: Zooming

    /// The zoom a page at `url` opens with in a normal window.
    func factor(for url: URL?) -> Double { zoom.factor(for: url) }

    private static var appWindows: [BrowserWindowController] { (NSApp.delegate as? AppDelegate)?.windows ?? [] }

    /// The private window showing `tab`, if it is in one.
    private static func privateWindow(of tab: Tab) -> BrowserWindowController? {
        appWindows.first { $0.isPrivate && $0.tabs.contains { $0 === tab } }
    }

    /// The settings `tab` follows: its private window's copy, or the shared ones.
    func settings(for tab: Tab) -> SiteZoom {
        if tab.isPrivate { return Self.privateWindow(of: tab)?.privateZoom ?? SiteZoom() }
        return zoom
    }

    /// Changes the settings `tab` follows. Only the shared ones are saved.
    private func update(for tab: Tab, _ change: (inout SiteZoom) -> Bool) {
        if tab.isPrivate {
            // A private tab without its window (shouldn't happen) changes nothing.
            guard let w = Self.privateWindow(of: tab), var z = w.privateZoom else { return }
            _ = change(&z)
            w.privateZoom = z
            return
        }
        if change(&zoom) { scheduleSave() }
    }

    /// The page on screen. Not `wv.url`: during a load that is already the
    /// next page, so ⌘+ while a slow link loads would be filed under a site
    /// you haven't seen (and a page could make that a host it never commits).
    private static func shownURL(_ tab: Tab) -> URL? { tab.committedURL }

    /// The tab's page at its site's zoom (after a commit or a wake-up).
    func apply(to tab: Tab) {
        guard let wv = tab.liveWebView else { return }
        // Pages without a site keep whatever zoom the tab gave them until
        // they navigate (pageCommitted resets them).
        let url = Self.shownURL(tab)
        guard SiteZoom.siteKey(url) != nil else { return }
        set(wv, to: settings(for: tab).factor(for: url))
    }

    /// After `tab.committedURL` is set. A new page without a site starts at 100%.
    func pageCommitted(in tab: Tab) {
        guard let wv = tab.liveWebView else { return }
        let url = Self.shownURL(tab)
        if SiteZoom.siteKey(url) == nil { set(wv, to: 1); return }
        apply(to: tab)
        update(for: tab) { $0.touch(url, at: Date()) }
    }

    func zoom(_ key: ZoomKey, in tab: Tab) {
        let wv = tab.webView
        let url = Self.shownURL(tab)
        let now = wv.pageZoom
        let next: Double
        switch key {
        case .zoomIn: next = SiteZoom.step(from: now, by: 1)
        case .zoomOut: next = SiteZoom.step(from: now, by: -1)
        case .actualSize: next = 1
        }
        guard SiteZoom.siteKey(url) != nil else {
            set(wv, to: next)
            NotificationCenter.default.post(name: Self.didChange, object: nil)
            return
        }
        update(for: tab) { $0.set(next, for: url, at: Date()) }
        // Every open tab on the same site follows (Safari and Chrome do).
        applyToAllTabs()
        set(wv, to: next) // even if unchanged (already at a limit)
    }

    /// Clear History: settings made since `date` (nil: all) go, and open
    /// tabs drop back to what is left.
    func clear(since date: Date?) {
        if let date { zoom.removeChanges(since: date) } else { zoom.removeAll() }
        // Private windows' copies came from the cleared settings: they forget too.
        for w in Self.appWindows where w.privateZoom != nil {
            if let date { w.privateZoom?.removeChanges(since: date) } else { w.privateZoom?.removeAll() }
        }
        pending?.cancel(); pending = nil
        save()
        applyToAllTabs()
    }

    /// Settings ▸ "Remove history items" (and its hourly check): a site's
    /// zoom goes with its history, here and in private windows' copies.
    func expire(now: Date) {
        let days = HistoryManager.keepDays
        var gone = zoom.expire(now: now, keepingDays: days)
        for w in Self.appWindows where w.privateZoom != nil {
            if w.privateZoom?.expire(now: now, keepingDays: days) == true { gone = true }
        }
        guard gone else { return }
        pending?.cancel(); pending = nil
        save()
        applyToAllTabs()
    }

    /// Sites whose zoom a period of `days` would remove now.
    func sitesOlder(thanDays days: Int, now: Date = Date()) -> Int {
        zoom.countChanged(before: History.cutoff(now: now, keepingDays: days))
    }

    /// Test aid: a zoom set at `date` (an old one, to expire).
    func setForTest(_ factor: Double, for url: URL?, at date: Date) {
        _ = zoom.set(factor, for: url, at: date)
        save()
    }

    /// The last history page of a site was forgotten (⇧⌫ in suggestions).
    func forget(site url: URL?) {
        for w in Self.appWindows where w.privateZoom != nil { _ = w.privateZoom?.set(1, for: url, at: Date()) }
        guard zoom.set(1, for: url, at: Date()) else { applyToAllTabs(); return }
        pending?.cancel(); pending = nil
        save()
        applyToAllTabs()
    }

    private func applyToAllTabs() {
        for w in Self.appWindows { for t in w.tabs { apply(to: t) } }
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }

    private func set(_ wv: WKWebView, to factor: Double) {
        let f = SiteZoom.clamp(factor)
        if abs(wv.pageZoom - f) > 0.0001 { wv.pageZoom = f }
    }

    // MARK: Saving

    /// Holding ⌘+ repeats: one write after the keys settle.
    private func scheduleSave() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.pending = nil; self?.save() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    private func save() {
        guard let url = file else { return }
        let snapshot = zoom
        io.async {
            if snapshot.isEmpty { try? FileManager.default.removeItem(at: url); return }
            do { try PrivateFile.write(try snapshot.encoded(), to: url) } catch {
                NSLog("zerosoft: zoom save failed: \(error.localizedDescription)")
            }
        }
    }

    private func deleteFile(_ url: URL) { io.async { try? FileManager.default.removeItem(at: url) } }

    /// App quit: pending writes reach the disk.
    func flush() {
        if pending != nil { pending?.cancel(); pending = nil; save() }
        io.sync {}
    }
}
