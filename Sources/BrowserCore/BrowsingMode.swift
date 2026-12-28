import Foundation

/// What a window keeps once it closes.
///
/// A private window (⇧⌘N) gets its own in-memory website data store: its
/// cookies, storage and cache are shared by its tabs only, never with normal
/// windows or other private windows, and vanish when it closes. Nothing it
/// does is written to disk by the browser (history, session, zoom). What the
/// user saves on purpose (bookmarks, downloaded files) is kept.
public enum BrowsingMode: Equatable, Sendable {
    case normal
    case `private`

    public var isPrivate: Bool { self == .private }

    /// Visits and titles go to history.
    public var recordsHistory: Bool { self == .normal }

    /// The window comes back after a quit or crash (session restore).
    public var savedInSession: Bool { self == .normal }

    /// Where a site's zoom is remembered.
    public enum ZoomMemory: Equatable, Sendable {
        /// The shared per-site settings, written to disk.
        case shared
        /// A copy of the shared settings taken when the window opened;
        /// changes stay in that window's memory and never go back.
        case windowCopy
    }

    public var zoomMemory: ZoomMemory { self == .normal ? .shared : .windowCopy }

    /// The window's cookie jar and storage outlive it.
    public var keepsWebsiteData: Bool { self == .normal }
}

extension SessionSnapshot {
    /// The session from the open windows, in order: private windows are
    /// never part of it, and windows without tabs are skipped.
    public static func from(_ windows: [(mode: BrowsingMode, window: Window)]) -> SessionSnapshot {
        let kept = windows.filter { $0.mode.savedInSession && !$0.window.tabs.isEmpty }.map(\.window)
        return SessionSnapshot(windows: Array(kept.prefix(maxWindows)))
    }
}
