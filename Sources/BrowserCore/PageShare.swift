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

    /// Whether sharing `url` leaves something out (tracking IDs, sign-in),
    /// for the share button's tool tip.
    public static func removesSomething(from url: URL?) -> Bool {
        guard let url, let shared = address(for: url) else { return false }
        return shared != url
    }
}
