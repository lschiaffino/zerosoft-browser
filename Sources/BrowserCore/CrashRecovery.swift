import Foundation

/// What a tab does when its WebContent process dies: a crash, or macOS
/// killing it to free memory (common on an 8 GB Mac).
/// - the tab in front reloads once on its own (like Safari);
/// - a background tab goes to sleep and reloads when you select it (no
///   surprise network or CPU for a tab you aren't looking at);
/// - a second crash within `window` stops: a "this page crashed" panel with
///   a Reload button, so a page that crashes on load can't loop; so does a
///   third crash at any pace (a page that dies a minute after each load);
/// - a form POST result is never reloaded by itself (that would send the
///   form again); the panel's Reload loads the address without the form.
public struct CrashRecovery: Sendable {
    public enum Reason: Equatable, Sendable {
        /// Crashed again soon after an automatic reload.
        case repeated
        /// The page was the result of a form submission.
        case postResult
        /// The user stopped a page that wasn't responding (never reloaded by itself).
        case stopped
    }

    public enum Action: Equatable, Sendable {
        case reload
        case sleep
        case showPanel(Reason)
    }

    public static let window: TimeInterval = 60
    /// Automatic recoveries before the panel, whatever the pace.
    public static let maxAutomatic = 2

    /// Crash times within `window` (memory only).
    public private(set) var recent: [Date] = []
    /// Crashes since the user last typed an address in this tab.
    public private(set) var total = 0

    public init() {}

    public mutating func crashed(at now: Date, isFrontTab: Bool, isPostResult: Bool) -> Action {
        recent = recent.filter { now.timeIntervalSince($0) < Self.window } + [now]
        total += 1
        if isPostResult { return .showPanel(.postResult) }
        if recent.count > 1 || total > Self.maxAutomatic { return .showPanel(.repeated) }
        return isFrontTab ? .reload : .sleep
    }

    /// The user typed an address: a new site starts with a clean record.
    public mutating func reset() { recent = []; total = 0 }

    public static func title(_ reason: Reason) -> String {
        switch reason {
        case .repeated: return "This page keeps crashing"
        case .postResult: return "This page crashed"
        case .stopped: return "You stopped this page"
        }
    }

    public static func detail(_ reason: Reason, host: String) -> String {
        let site = host.isEmpty ? "The page" : host
        switch reason {
        case .repeated:
            return "\(site) stopped working again soon after a reload, so it wasn't reloaded by itself. The rest of the browser is fine."
        case .postResult:
            return "\(site) stopped working. It was the result of a form you sent, so it wasn't reloaded by itself: that would send the form again. Reload opens the address without the form."
        case .stopped:
            return "\(site) wasn\u{2019}t responding, so it was stopped. The rest of the browser is fine. Reload to try it again."
        }
    }
}
