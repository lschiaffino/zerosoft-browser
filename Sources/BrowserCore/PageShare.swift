import Foundation

/// File ▸ Share… and the toolbar's share button: what goes to Messages,
/// Mail, AirDrop, Notes. Pure logic, unit-tested; the picker is in the app
/// (PageSharing.swift).
///
/// Only the page's address is shared, never anything the page supplies.
/// The address leaves without the tracking parameters link tracking
/// protection removes (Safari does this only in Private Browsing unless its
/// Advanced Tracking protection is on for all browsing; Chrome never), and
/// without a `user:password@` part: a link with credentials in it would
/// hand the password to whoever receives it.
public enum PageShare {
    /// The address to share for the page on screen, or nil when there's
    /// nothing to share (no page, the start page, file:, data:, about:,
    /// blob:). `url` must be the committed address, not an in-flight load.
    public static func address(for url: URL?) -> URL? {
        guard let url, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty else { return nil }
        var out = url
        if url.user != nil || url.password != nil {
            guard var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
            comps.user = nil
            comps.password = nil
            guard let stripped = comps.url, stripped.user == nil, stripped.password == nil else { return nil }
            out = stripped
        }
        // Only parameters come out (`clean`), never a click-logging redirect
        // unwrapped as Copy Link Without Tracking does for a link: what's
        // shared is always the site on screen, whatever its address says.
        if let clean = LinkTracking.clean(out), clean.url.user == nil, clean.url.password == nil,
           clean.url.host?.lowercased() == out.host?.lowercased() { out = clean.url }
        return out
    }

    /// Characters of the page's title the share preview keeps at most.
    public static let previewTitleLength = 120

    /// The title for the share menu's own link preview (the browser hands
    /// the menu a finished preview, so the system never loads the page
    /// itself to build one: see PageSharing.swift). The title as the tab
    /// strip shows it, cleaned (no bidi overrides, invisible or stacked
    /// characters) and capped; the host (as the address bar shows it: IDN in
    /// Unicode only when safe) when the page has none, or
    /// when `title` belongs to another address (the tab's title lags a
    /// load). Nil when there's nothing to share.
    public static func previewTitle(_ title: String?, titleURL: URL?, for url: URL?) -> String? {
        guard let shared = address(for: url), let host = shared.host?.lowercased(), !host.isEmpty else { return nil }
        let site = HostDisplay.displayHost(host)
        guard let titleURL, address(for: titleURL) == shared,
              let clean = PageTitle.clean(title, maxLength: previewTitleLength) else { return site }
        return clean
    }

    /// Whether sharing `url` leaves something out (tracking IDs, sign-in),
    /// for the share button's tool tip.
    public static func removesSomething(from url: URL?) -> Bool {
        guard let url, let shared = address(for: url) else { return false }
        return shared != url
    }
}
