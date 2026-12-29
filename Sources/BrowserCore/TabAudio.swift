import Foundation

/// Sound from a tab: whether the page is playing audio (WebKit's
/// `_isPlayingAudio`) and whether the user muted the tab. Drives the mark in
/// the tab strip, the address-bar speaker and the tab menu item, so the user
/// can always find which tab is making noise and silence it.
public struct TabAudio: Equatable, Sendable {
    /// WebKit says the page is producing sound now. A muted page usually
    /// stops reporting it; the muted mark stays anyway (see `showsMark`).
    public var isPlaying: Bool
    /// The user muted this tab. It stays muted across navigations and when
    /// the tab sleeps and wakes, until the user unmutes it; a page can't
    /// change it.
    public var isMuted: Bool

    public init(isPlaying: Bool = false, isMuted: Bool = false) {
        self.isPlaying = isPlaying
        self.isMuted = isMuted
    }

    /// The tab and the address bar show a speaker: playing, or muted (so a
    /// muted tab is never forgotten).
    public var showsMark: Bool { isPlaying || isMuted }

    /// SF Symbol for the mark; nil when there is nothing to show.
    public var symbol: String? {
        if isMuted { return "speaker.slash.fill" }
        if isPlaying { return "speaker.wave.2.fill" }
        return nil
    }

    /// Tooltip and accessibility text; empty when there is nothing to show.
    public var label: String {
        if isMuted { return "Tab muted" }
        if isPlaying { return "Playing audio" }
        return ""
    }

    /// The tab menu item, as in Safari.
    public var menuTitle: String { isMuted ? "Unmute Tab" : "Mute Tab" }

    /// Sound you can hear: playing and not muted (WebKit keeps reporting
    /// a muted page as playing).
    public var isAudible: Bool { isPlaying && !isMuted }

    /// Mute Other Tabs: the tabs (every window's, one list) you can hear
    /// now, except the one at `keeping`. Silent tabs are left alone, so
    /// they don't all get a muted mark.
    public static func othersToMute(_ tabs: [TabAudio], keeping: Int?) -> [Int] {
        tabs.indices.filter { $0 != keeping && tabs[$0].isAudible }
    }

    /// Unmute Other Tabs: every muted tab except the one at `keeping`.
    public static func othersToUnmute(_ tabs: [TabAudio], keeping: Int?) -> [Int] {
        tabs.indices.filter { $0 != keeping && tabs[$0].isMuted }
    }
}

/// The speaker in the address bar, as in Safari: the front tab's own sound
/// when it plays or is muted; otherwise, while other tabs (any window) can
/// be heard, a speaker for them, so a sound playing somewhere is silenced
/// in one click without hunting for its tab.
public enum AddressBarAudio: Equatable, Sendable {
    case hidden
    case tab(TabAudio)
    case others

    public static func state(front: TabAudio, othersAudible: Bool) -> AddressBarAudio {
        if front.showsMark { return .tab(front) }
        return othersAudible ? .others : .hidden
    }

    public var isShown: Bool { self != .hidden }

    public var symbol: String? {
        switch self {
        case .hidden: return nil
        case .tab(let a): return a.symbol
        case .others: return "speaker.wave.2"
        }
    }

    /// The tooltip: what a click does (and ⌥-click, when it does more).
    public var toolTip: String? {
        switch self {
        case .hidden: return nil
        case .tab(let a): return a.isMuted ? "Tab muted. Click to unmute." : "Playing audio. Click to mute; ⌥-click to mute other tabs."
        case .others: return "Other tabs are playing audio. Click to mute them."
        }
    }

    public var accessibilityLabel: String? {
        switch self {
        case .hidden: return nil
        case .tab(let a): return a.isMuted ? "Unmute tab" : "Mute tab"
        case .others: return "Mute other tabs"
        }
    }
}

/// The page muted state WebKit keeps for a page (`_mediaMutedState` /
/// `_setPageMuted:`). One call sets every bit at once, so muting sound must
/// not touch the camera, microphone or screen-capture bits: a mute that
/// cleared them would resume a camera or microphone the user had paused.
public enum PageMuteBits {
    /// `_WKMediaAudioMuted`
    public static let audio: UInt = 1 << 0
    /// `_WKMediaCaptureDevicesMuted` (camera and microphone together)
    public static let captureDevices: UInt = 1 << 1
    /// `_WKMediaScreenCaptureMuted`
    public static let screenCapture: UInt = 1 << 2

    /// The state to set so sound is muted or not, keeping every other bit as
    /// it is now. WebKit has one bit for camera and microphone together and
    /// doesn't report a single paused device in it: if either device is
    /// `paused`, the capture bit is set (fail-safe: the change can only
    /// pause, never resume). The caller then un-pauses the other device
    /// (`devicesToResume`), so each one ends as it began.
    /// `paused`: paused per WebKit's report or by the user in this tab (the
    /// report arrives after the pause takes effect, so it can lag).
    public static func state(current: UInt, audioMuted: Bool, paused: Set<MediaDevice>) -> UInt {
        var s = current & ~audio
        if audioMuted { s |= audio }
        if !paused.isEmpty { s |= captureDevices }
        return s
    }

    /// Devices the capture bit paused that weren't paused before: un-paused
    /// right after through the public per-device calls. Includes a device
    /// not in use, so a later getUserMedia doesn't start out silenced.
    public static func devicesToResume(paused: Set<MediaDevice>, newState: UInt) -> [MediaDevice] {
        guard newState & captureDevices != 0 else { return [] }
        return MediaDevice.allCases.filter { !paused.contains($0) }
    }
}
