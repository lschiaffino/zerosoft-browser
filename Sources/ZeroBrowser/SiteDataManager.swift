import AppKit
import BrowserCore
import WebKit

/// Cookies and website data in a window's store: what a site keeps, clear
/// one site (Site Info), or everything changed since a date (Clear History).
/// Which records belong to a site is decided by `SiteData` (BrowserCore).
enum SiteDataManager {
    /// Off in test modes: a test only ever clears an in-memory store, never
    /// a persistent one (the user's real cookies, or a future profile's).
    static var allowsDefaultStore = true

    static func mayClear(_ store: WKWebsiteDataStore) -> Bool {
        allowsDefaultStore || !store.isPersistent
    }

    /// The records holding `host`'s data, and the site name to show.
    static func records(forHost host: String, in store: WKWebsiteDataStore,
                        completion: @escaping ([WKWebsiteDataRecord], String) -> Void) {
        store.fetchDataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes()) { all in
            let names = SiteData.recordNames(forHost: host, among: all.map(\.displayName))
            let mine = all.filter { names.contains($0.displayName) }
            completion(mine, SiteData.siteName(forHost: host, among: all.map(\.displayName)))
        }
    }

    /// Removes every kind of data held by the records named `siteName` (the
    /// name the confirmation showed). `completion` gets how many records
    /// went (0 when the store may not be cleared).
    static func clear(siteName: String, in store: WKWebsiteDataStore, completion: @escaping (Int) -> Void) {
        guard mayClear(store) else { print("site data: refusing to clear a persistent store in a test"); completion(0); return }
        store.fetchDataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes()) { all in
            let names = SiteData.recordNames(named: siteName, among: all.map(\.displayName))
            let mine = all.filter { names.contains($0.displayName) }
            guard !mine.isEmpty else { completion(0); return }
            store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), for: mine) { completion(mine.count) }
        }
    }

    /// Clear History's optional part: all data modified since `date` (nil: all).
    static func clear(since date: Date?, in store: WKWebsiteDataStore, completion: @escaping () -> Void = {}) {
        guard mayClear(store) else { print("site data: refusing to clear a persistent store in a test"); completion(); return }
        store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: date ?? .distantPast, completionHandler: completion)
    }
}

extension BrowserWindowController {
    /// Site Info ▸ Clear Cookies and Site Data…: asks first (Return is
    /// Cancel), then clears the named site's records in this window's store.
    func confirmClearSiteData(siteName: String) {
        siteInfoPopoverClose()
        guard let window else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Clear cookies and site data for “\(siteName)”?"
        let place = isPrivate ? "in this private window" : "in this browser"
        alert.informativeText = "You'll be signed out of \(siteName) \(place), and what it stored (cookies, saved data, cached files) is deleted, for every port and subdomain it covers. Open pages from it keep what they already loaded until you reload them."
        let clear = alert.addButton(withTitle: "Clear")
        clear.hasDestructiveAction = true
        let cancel = alert.addButton(withTitle: "Cancel")
        siteDataAlertForTest = alert
        let escape = SheetKeys.escapeCancels(alert, on: window)
        alert.beginSheetModal(for: window) { [weak self] response in
            SheetKeys.remove(escape)
            self?.siteDataAlertForTest = nil
            guard response == .alertFirstButtonReturn, let self else { return }
            SiteDataManager.clear(siteName: siteName, in: self.dataStore) { _ in }
        }
        // NSAlert assigns key equivalents while laying out: set ours once
        // it is on screen. Return is Cancel (Escape too); Clear has no key.
        clear.keyEquivalent = ""
        cancel.keyEquivalent = "\r"
    }
}
