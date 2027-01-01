import Foundation

/// Sending a form again: reloading the result of a POST, or going back or
/// forward to one WebKit can't show from its cache. The same form data goes
/// to the site a second time, which can repeat what the site did (a
/// purchase, a payment, a post). Safari and Chrome ask first; so do we,
/// with a native sheet the page can't draw or click.
public enum FormResubmission {
    /// How WebKit reported a main-frame navigation (`WKNavigationType`,
    /// without importing WebKit here).
    public enum Kind: Sendable {
        case formResubmitted, reload, backForward, other
    }

    /// Whether the navigation sends a form again. WebKit reports
    /// `.formResubmitted` for these; a reload or history load that still
    /// carries a POST counts too, whatever it was labelled.
    public static func resends(_ kind: Kind, method: String?) -> Bool {
        switch kind {
        case .formResubmitted: return true
        case .reload, .backForward: return method?.uppercased() == "POST"
        case .other: return false
        }
    }
}

/// The mark our own Reload/Back/Forward commands leave for the next
/// main-frame policy decision: that navigation is the user's.
///
/// - `matches`: only for the kind of navigation the command starts, and only
///   shortly after it. A form re-send it triggers asks as the user's.
/// - `isFor`: Back/Forward vouch for a new site (a refill of the tab's
///   permission question budget) only when the navigation goes to the entry
///   they went to. A Back onto a `pushState` entry never reaches the policy
///   decision, so the mark is still live when the page's `popstate` handler
///   calls `history.go(-n)`; without this the page would pick the site
///   "the user's" Back lands on. WebKit's Back/Forward can skip entries a
///   script made without a click, so this can miss a real Back: that only
///   means no refill (fewer questions), which is why the re-send standing
///   doesn't use it.
public struct UserNavigationMark: Sendable {
    public enum Kind: Sendable { case reload, history }
    public let kind: Kind
    public let at: TimeInterval
    /// Back/Forward: the entry's address as the back-forward list has it
    /// (never its pre-redirect address, which can be on another site).
    public let target: URL?

    public static let lifetime: TimeInterval = 2

    public init(kind: Kind, at: TimeInterval, target: URL? = nil) {
        self.kind = kind
        self.at = at
        self.target = target
    }

    public func matches(_ type: FormResubmission.Kind, now: TimeInterval) -> Bool {
        guard now - at >= 0, now - at < Self.lifetime else { return false }
        switch kind {
        case .reload: return type == .reload || type == .formResubmitted
        case .history: return type == .backForward || type == .formResubmitted
        }
    }

    /// The navigation to `url` goes to the mark's own entry (the same
    /// document: WebKit's request can name another #fragment entry of it).
    public func isFor(_ url: URL?) -> Bool {
        guard kind == .history, let url, let target else { return false }
        return Self.document(url) == Self.document(target)
    }

    /// The address without its #fragment (string-wise, so both sides are cut the same way).
    static func document(_ url: URL) -> String {
        let s = url.absoluteString
        return s.firstIndex(of: "#").map { String(s[..<$0]) } ?? s
    }
}

/// Per tab: whether a resubmission may show the question.
///
/// - The user's own ⌘R, Reload Tab, toolbar Reload, Back or Forward always
///   asks (unless a question is already up).
/// - A resubmission the page started (`history.back()`; WebKit already turns
///   its `location.reload()` into a GET) or a swipe (we can't tell them
///   apart) asks at most once until the user next types an address, and
///   never after a Cancel: a page can't loop the sheet (not even by sending
///   a new form of its own and going back) to wear the user down into "Send".
/// - Anything that can't be asked right now (another sheet up, tab not in
///   front, a question already waiting) is refused, never sent.
public struct FormResubmissionGate: Sendable {
    public enum Decision: Equatable, Sendable { case ask, refuse }

    /// A question is on screen; its answer hasn't come back.
    public private(set) var asking = false
    /// The page side already had its one question since the user last
    /// typed an address, or the user said Cancel.
    public private(set) var pageQuiet = false

    public init() {}

    public mutating func decide(userStarted: Bool, canAsk: Bool) -> Decision {
        guard canAsk, !asking else { return .refuse }
        if !userStarted {
            if pageQuiet { return .refuse }
            pageQuiet = true
        }
        asking = true
        return .ask
    }

    /// The user answered (or the question went away: tab closed → `send` false).
    public mutating func answered(send: Bool) {
        asking = false
        if !send { pageQuiet = true }
    }

    /// The user typed an address (a page can't do that): the page side
    /// gets one question again. Not on other commits: a page can commit
    /// pages of its own (script form posts) as often as it likes.
    public mutating func userNavigated() { pageQuiet = false }
}
