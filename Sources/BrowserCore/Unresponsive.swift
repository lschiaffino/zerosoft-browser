import Foundation

/// A page whose WebContent process stopped answering: a script stuck in a
/// loop (`for (;;) {}`), a scam page that freezes the tab on purpose, or a
/// very slow page. WebKit notices when an input event or other message goes
/// unanswered for ~3 s and tells us; it tells us again when the process
/// answers. While it's hung the tab shows a native bar (Wait / Stop Page).
///
/// "Wait" hides the bar for `waitInterval`; if the page still hasn't
/// answered by then the bar comes back (WebKit doesn't report "still
/// unresponsive" a second time).
///
/// WebKit only checks while it waits on an answer to input. A tab that froze
/// in the background shows a dead page when you switch to it, with no bar
/// until you click. So selecting a tab sends it a probe (an empty script in
/// an isolated world, which the page can't see); no answer within
/// `probeTimeout` counts as unresponsive, and the late answer clears it.
public struct UnresponsiveState: Sendable, Equatable {
    public static let waitInterval: TimeInterval = 10
    /// WebKit's own threshold (~3 s), so a page that is only busy for a
    /// moment after you switch to it gets no bar.
    public static let probeTimeout: TimeInterval = 3

    /// When WebKit reported the process unresponsive (uptime seconds), nil while it answers.
    public private(set) var since: TimeInterval?
    /// The user chose Wait: the bar stays hidden until then.
    public private(set) var hiddenUntil: TimeInterval?
    /// Set by our probe, not by WebKit: only the probe's (late) answer clears
    /// it, since WebKit never reports "responsive again" for a hang it didn't see.
    public private(set) var fromProbe = false

    public init() {}

    public var isUnresponsive: Bool { since != nil }

    /// WebKit's report. It owns the state from then on (it will report the end).
    public mutating func becameUnresponsive(now: TimeInterval) {
        if since == nil { since = now }
        fromProbe = false
    }

    /// The probe got no answer in `probeTimeout`.
    public mutating func probeTimedOut(now: TimeInterval) {
        guard since == nil else { return }
        since = now
        fromProbe = true
    }

    /// The probe's answer arrived (however late): the process answers.
    public mutating func probeAnswered() {
        if fromProbe { becameResponsive() }
    }

    /// The process answered, was stopped, or the tab got a new process.
    public mutating func becameResponsive() {
        since = nil
        hiddenUntil = nil
        fromProbe = false
    }

    public mutating func wait(now: TimeInterval) {
        guard since != nil else { return }
        hiddenUntil = now + Self.waitInterval
    }

    /// Ends a Wait early (⌘R on a page whose stop would take other tabs along).
    public mutating func showAgain() { hiddenUntil = nil }

    public func showsBar(now: TimeInterval) -> Bool {
        guard since != nil else { return false }
        guard let hiddenUntil else { return true }
        return now >= hiddenUntil
    }

    /// When to look again (the end of a Wait), nil if nothing is pending.
    public func nextCheck(now: TimeInterval) -> TimeInterval? {
        guard since != nil, let hiddenUntil, hiddenUntil > now else { return nil }
        return hiddenUntil
    }
}

/// Stopping a hung page ends its WebContent process. WebKit can put several
/// tabs of one site in the same process (a window.open popup shares its
/// opener's, even after either goes to another site): those stop too, so
/// the bar names them first.
public enum UnresponsiveText {
    /// Hosts named in the bar, at most; the rest are counted.
    public static let maxNamedHosts = 3

    public static func title(host: String) -> String {
        host.isEmpty ? "This page isn\u{2019}t responding" : "\(host) isn\u{2019}t responding"
    }

    /// `otherTabHosts`: the site of each other open tab that shares the
    /// page's process ("" when it has none, e.g. about:blank).
    public static func detail(otherTabHosts: [String]) -> String {
        let base = "A script on the page is busy. You can wait, or stop the page."
        let n = otherTabHosts.count
        guard n > 0 else { return base }
        var hosts: [String] = []
        for h in otherTabHosts.map({ $0.lowercased() }) where !h.isEmpty && !hosts.contains(h) { hosts.append(h) }
        let tabs = n == 1 ? "1 other tab" : "\(n) other tabs"
        guard !hosts.isEmpty else { return base + " Stopping it also stops \(tabs)." }
        var named = hosts.prefix(maxNamedHosts).joined(separator: ", ")
        if hosts.count > maxNamedHosts { named += " and \(hosts.count - maxNamedHosts) more" }
        return base + " Stopping it also stops \(tabs): \(named)."
    }
}
