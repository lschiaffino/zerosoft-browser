import Foundation

/// What the suspension policy needs to know about one tab. Pure data, so the
/// decision is unit-tested without WebKit.
public struct TabActivity: Equatable, Sendable {
    public var id: Int
    public var isCurrent: Bool
    public var isSuspended: Bool
    public var isLoading: Bool
    /// Audio/video playing or capturing camera/mic: suspending would cut it off.
    public var isPlayingMedia: Bool
    public var isPinned: Bool
    /// The page is the result of a form POST: restoring it could re-send the form.
    public var isPostResult: Bool
    /// Last time the user looked at this tab.
    public var lastActive: Date

    public init(id: Int, isCurrent: Bool = false, isSuspended: Bool = false, isLoading: Bool = false,
                isPlayingMedia: Bool = false, isPinned: Bool = false, isPostResult: Bool = false, lastActive: Date) {
        self.id = id; self.isCurrent = isCurrent; self.isSuspended = isSuspended; self.isLoading = isLoading
        self.isPlayingMedia = isPlayingMedia; self.isPinned = isPinned
        self.isPostResult = isPostResult; self.lastActive = lastActive
    }
}

/// Decides which background tabs to suspend (tear down their WebContent
/// process, keep URL + back/forward list) to save memory. Safari never does
/// this; Chrome's Memory Saver and Edge's sleeping tabs do.
public struct SuspensionPolicy: Equatable, Sendable {
    public enum Trigger: Sendable {
        /// Periodic check: only tabs idle longer than `idleTimeout`.
        case timer
        /// macOS memory-pressure warning: every eligible background tab.
        case memoryPressure
    }

    /// Background idle time before a tab is suspended. `nil` = never on timer.
    public var idleTimeout: TimeInterval?
    /// Tabs always kept alive besides the current one (most recently used first).
    public var keepAliveCount: Int

    public init(idleTimeout: TimeInterval? = 10 * 60, keepAliveCount: Int = 0) {
        self.idleTimeout = idleTimeout
        self.keepAliveCount = max(0, keepAliveCount)
    }

    public static let `default` = SuspensionPolicy()

    /// Whether a tab may be suspended at all, regardless of timing.
    public static func isEligible(_ t: TabActivity) -> Bool {
        !t.isCurrent && !t.isSuspended && !t.isLoading && !t.isPlayingMedia && !t.isPinned && !t.isPostResult
    }

    /// Ids of tabs to suspend now, least recently used first.
    public func tabsToSuspend(_ tabs: [TabActivity], now: Date, trigger: Trigger) -> [Int] {
        let protected = Set(tabs.filter { !$0.isCurrent && !$0.isSuspended }
            .sorted { $0.lastActive > $1.lastActive }
            .prefix(keepAliveCount).map(\.id))
        return tabs
            .filter { Self.isEligible($0) && !protected.contains($0.id) }
            .filter { t in
                switch trigger {
                case .memoryPressure: return true
                case .timer:
                    guard let idleTimeout else { return false }
                    return now.timeIntervalSince(t.lastActive) >= idleTimeout
                }
            }
            .sorted { $0.lastActive < $1.lastActive }
            .map(\.id)
    }
}
