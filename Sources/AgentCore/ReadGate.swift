import Foundation

/// The agent reads one page at a time. A page's answer is used only if it is
/// the latest read, it came back within `timeout`, and the user is still on
/// the tab it was read from. So:
/// - a frozen page (`for (;;) {}`) can't leave the agent stuck on
///   "reading…" forever;
/// - a slow page's answer is never shown, or planned against, as if it were
///   the tab the user is looking at now (an instruction typed for tab B must
///   not run on data from tab A);
/// - an older read that finishes late can't overwrite a newer one.
public struct AgentReadGate: Sendable {
    public static let timeout: TimeInterval = 5

    public enum Verdict: Equatable, Sendable {
        /// Show it and plan with it.
        case use
        /// A newer read started since: drop silently (that one reports).
        case superseded
        /// It already timed out (the user was told): drop silently.
        case late
        /// The user moved to another tab: drop, and say so.
        case tabChanged
    }

    public private(set) var generation = 0
    /// The read still waiting for an answer, if any.
    public private(set) var pending: Int?

    public init() {}

    /// A new read starts; any older one becomes void.
    public mutating func begin() -> Int {
        generation += 1
        pending = generation
        return generation
    }

    /// The timeout fired for `read`. True if it was still waiting (tell the
    /// user); false if it was answered or superseded meanwhile.
    public mutating func timeOut(_ read: Int) -> Bool {
        guard pending == read else { return false }
        pending = nil
        return true
    }

    /// The page answered `read`. `sameTab`: the current tab is the one it was read from.
    public mutating func answer(_ read: Int, sameTab: Bool) -> Verdict {
        guard read == generation else { return .superseded }
        guard pending == read else { return .late }
        pending = nil
        return sameTab ? .use : .tabChanged
    }

    /// The read failed before it started (no tab, page known to be frozen).
    public mutating func fail(_ read: Int) {
        if pending == read { pending = nil }
    }
}

public enum AgentReadText {
    public static func notResponding(host: String) -> String {
        let site = host.isEmpty ? "This page" : host
        return "\(site) isn\u{2019}t responding, so the agent couldn\u{2019}t read it. Nothing was read or sent. Stop the page or wait, then try again."
    }

    public static let tabChanged = "The page changed (another tab, or another address in this one), so what the agent read wasn\u{2019}t used. Run it again on this page."
}
