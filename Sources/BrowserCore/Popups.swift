import Foundation

/// Pop-up windows (`window.open`, `target=_blank`, form targets), decided per
/// opener tab:
/// - without a user gesture (on load, from a timer, from a script `click()`)
///   a popup is blocked and listed for the user, unless the user allowed the
///   site (and the request comes from that site, not an embedded frame);
/// - a gesture opens one popup in the whole window: further ones within
///   `gestureWindow` are blocked (Chrome consumes the activation the same
///   way), so one click can't open a burst of tabs, not even by having each
///   new about:blank popup open the next one;
/// - every allowed popup also spends from a `PopupBurst` shared by the whole
///   window, so popups opening popups can't multiply into a tab bomb.
public struct PopupGate: Sendable {
    public enum Decision: Equatable, Sendable {
        /// Open it. `foreground`: select the new tab (only for a gesture; a
        /// page can't move the user to another tab on its own).
        case allow(foreground: Bool)
        case block
    }

    public struct Blocked: Equatable, Sendable {
        /// Stable across list changes: the menu finds its entry by id, so a
        /// page adding popups while the menu is open can't swap the pick.
        public let id: Int
        /// The address the page asked for (may be empty or about:blank).
        public let url: String
        /// Host of the frame that asked ("" for opaque origins).
        public let frameHost: String
        /// The request came from an embedded frame, not the page.
        public let fromSubframe: Bool
        /// Only http(s) popups can be opened from the menu.
        public var canOpen: Bool { Self.isWeb(url) }
        static func isWeb(_ s: String) -> Bool {
            guard let u = URL(string: s), let scheme = u.scheme?.lowercased(), let host = u.host, !host.isEmpty else { return false }
            return scheme == "http" || scheme == "https"
        }
    }

    public static let gestureWindow: TimeInterval = 1
    /// Blocked popups kept for the menu (newest kept).
    public static let maxListed = 5

    /// Newest last, at most `maxListed`.
    public private(set) var blocked: [Blocked] = []
    /// Every popup blocked on this page, including ones no longer listed.
    public private(set) var blockedCount = 0
    private var nextID = 1

    public init() {}

    /// `userInitiated`: WebKit says the request comes from a user gesture.
    /// `siteAllowed`: the user allowed popups for the tab's site and the
    /// request comes from it (see `exceptionApplies`).
    /// `burst`: the window's shared state (click budget and burst limit).
    public mutating func decide(userInitiated: Bool, siteAllowed: Bool, now: TimeInterval, burst: inout PopupBurst) -> Decision {
        guard burst.hasRoom(now: now) else { return .block }
        let gestureFree = burst.lastGestureAllowed.map { now - $0 >= Self.gestureWindow || $0 > now } ?? true
        let decision: Decision
        if userInitiated && gestureFree {
            burst.lastGestureAllowed = now
            decision = .allow(foreground: true)
        } else if siteAllowed {
            decision = .allow(foreground: false)
        } else {
            return .block
        }
        burst.spend(now: now)
        return decision
    }

    /// A link the user ⌘-clicked or middle-clicked into a new tab. One real
    /// click with a modifier is one tab the user asked for (the app allows
    /// one per user gesture: a page's synthetic ⌘-clicks inside one real
    /// click share its gesture and get at most that one), so neither the 1 s click
    /// budget nor the burst limit stops it: ⌘-clicking ten results in a row
    /// opens ten tabs, as in Safari. It does use up this click's budget, so
    /// a pop-up a later handler of the same click asks for is blocked.
    public static func userOpenedLink(now: TimeInterval, burst: inout PopupBurst) {
        burst.lastGestureAllowed = now
    }

    public mutating func recordBlocked(url: String, frameHost: String, fromSubframe: Bool) {
        blockedCount += 1
        blocked.append(Blocked(id: nextID, url: String(url.prefix(4096)), frameHost: frameHost.lowercased(), fromSubframe: fromSubframe))
        nextID += 1
        if blocked.count > Self.maxListed { blocked.removeFirst(blocked.count - Self.maxListed) }
    }

    public func entry(id: Int) -> Blocked? { blocked.first { $0.id == id } }

    /// The user opened this blocked popup from the menu: no longer listed.
    public mutating func remove(id: Int) { blocked.removeAll { $0.id == id } }

    /// A new page committed in the tab: the list describes the old page.
    public mutating func pageChanged() {
        blocked = []
        blockedCount = 0
    }

    /// The site exception covers the page and its own subdomains' frames,
    /// never a third-party (ad) frame or an opaque (sandboxed) one.
    public static func exceptionApplies(site: String, frameHost: String) -> Bool {
        let s = site.lowercased(), f = frameHost.lowercased()
        guard !s.isEmpty, !f.isEmpty else { return false }
        return f == s || f.hasSuffix("." + s)
    }

    /// One menu line for a blocked address, host first: the real host
    /// (no user:password@ prefix, which can pose as another site) is never
    /// cut except from the left, keeping the registrable end; only the path
    /// is shortened. One line, no invisible or bidi characters.
    public static func label(for url: String, maxPath: Int = 40) -> String {
        guard let u = URLComponents(string: url), let scheme = u.scheme?.lowercased(),
              scheme == "http" || scheme == "https", let host = u.host, !host.isEmpty else {
            let clean = PageDialogText.defaultValue(url).trimmingCharacters(in: .whitespaces)
            if clean.isEmpty || clean == "about:blank" { return "Blank page" }
            let scheme = clean.split(separator: ":", maxSplits: 1).first.map(String.init) ?? ""
            return scheme.isEmpty || scheme.count > 20 ? "Non-web address" : "\(scheme.lowercased()): address"
        }
        var shownHost = self.host(host)
        if let port = u.port { shownHost += ":\(port)" }
        var rest = u.percentEncodedPath
        if let q = u.percentEncodedQuery { rest += "?" + q }
        rest = PageDialogText.defaultValue(rest)
        if rest == "/" { rest = "" }
        if rest.count > maxPath { rest = String(rest.prefix(maxPath - 1)) + "…" }
        return shownHost + rest
    }

    /// A host for display: lowercased, clean, and if very long cut from the
    /// left so the end (the part that names the real site) stays.
    public static func host(_ raw: String, max: Int = 60) -> String {
        let h = PageDialogText.defaultValue(raw).lowercased()
        guard h.count > max else { return h }
        return "…" + String(h.suffix(max - 1))
    }
}

/// Per-window popup state shared by all its tabs: the last popup a click
/// opened (one per click), and allowed popups over a sliding window of time,
/// so a page (or a chain of popups opening popups) stops at `limit`, even
/// on an allowed site.
public struct PopupBurst: Sendable {
    public static let window: TimeInterval = 10
    public static let limit = 10
    private var times: [TimeInterval] = []
    var lastGestureAllowed: TimeInterval?
    public init() {}
    public mutating func hasRoom(now: TimeInterval) -> Bool {
        times.removeAll { now - $0 >= Self.window || $0 > now }
        return times.count < Self.limit
    }
    public mutating func spend(now: TimeInterval) { times.append(now) }
}

/// Sites the user allowed to open popups without a click. Memory only,
/// until quit (like the HTTPS-only exceptions); exact host, lowercased.
public struct PopupExceptions: Sendable {
    private var hosts: Set<String> = []
    public init() {}
    public func isAllowed(_ host: String) -> Bool {
        let h = host.lowercased()
        return !h.isEmpty && hosts.contains(h)
    }
    public mutating func allow(_ host: String) {
        let h = host.lowercased()
        if !h.isEmpty { hosts.insert(h) }
    }
    public mutating func revoke(_ host: String) { hosts.remove(host.lowercased()) }
}
