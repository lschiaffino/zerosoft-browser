import Foundation

/// What a tab is capturing right now, as WebKit reports it
/// (`cameraCaptureState` / `microphoneCaptureState`). The tab strip, the
/// address-bar button and its menu are drawn from this, so they show what
/// is really in use and go away when capture stops.
public enum CaptureState: Sendable {
    /// Not capturing.
    case none
    /// Capturing: the site gets live video / sound.
    case active
    /// Paused by the user: the device stays open but the site gets black
    /// frames / silence. The site still holds its grant, so it can stop the
    /// track and open a live one again; the indicator then turns red.
    case paused
}

public struct MediaCaptureStatus: Equatable, Sendable {
    public var camera: CaptureState
    public var microphone: CaptureState

    public init(camera: CaptureState = .none, microphone: CaptureState = .none) {
        self.camera = camera
        self.microphone = microphone
    }

    public static let idle = MediaCaptureStatus()

    public func state(_ device: MediaDevice) -> CaptureState {
        device == .camera ? camera : microphone
    }

    /// Some device is open (live or paused): the indicator shows.
    public var isCapturing: Bool { camera != .none || microphone != .none }
    /// Some device is live: the indicator is red.
    public var isLive: Bool { camera == .active || microphone == .active }

    /// Devices open, camera first.
    public var devicesInUse: [MediaDevice] { MediaDevice.allCases.filter { state($0) != .none } }

    /// SF Symbol for the tab and the button: the first live device, camera
    /// first; a paused camera with a live microphone shows the microphone
    /// (what is actually reaching the site). Nil when idle.
    public var symbol: String? {
        if camera == .active { return "video.fill" }
        if microphone == .active { return "mic.fill" }
        if camera == .paused { return "video.slash.fill" }
        if microphone == .paused { return "mic.slash.fill" }
        return nil
    }

    /// "Using your camera and microphone", "Using your microphone; camera
    /// paused", "Camera and microphone paused". Empty when idle.
    public var label: String {
        let live = devicesInUse.filter { state($0) == .active }
        let paused = devicesInUse.filter { state($0) == .paused }
        var parts: [String] = []
        if !live.isEmpty { parts.append("Using your \(Self.names(live))") }
        if !paused.isEmpty {
            let p = "\(Self.names(paused)) paused"
            parts.append(parts.isEmpty ? p.prefix(1).uppercased() + p.dropFirst() : p)
        }
        return parts.joined(separator: "; ")
    }

    static func names(_ devices: [MediaDevice]) -> String {
        MediaRequestKind(Set(devices)).label
    }

    /// What the address-bar button's menu offers.
    public enum Action: Equatable, Sendable {
        case pause(MediaDevice)
        case resume(MediaDevice)
        /// Stops every device in this tab; the grant stays, so the page may
        /// start again without asking.
        case stop
        /// Stops, and forgets every grant for the page's site: it has to
        /// ask again.
        case stopAndRevoke
    }

    public struct MenuItem: Equatable, Sendable {
        public let title: String
        public let action: Action?   // nil: separator
        public static let separator = MenuItem(title: "", action: nil)
    }

    /// Pause/Resume per device (each on its own: pausing the camera doesn't
    /// mute you), then Stop, then Stop and Don't Allow on `site`.
    public func menu(site: String) -> [MenuItem] {
        guard isCapturing else { return [] }
        var items: [MenuItem] = []
        for d in devicesInUse {
            let name = d == .camera ? "Camera" : "Microphone"
            items.append(state(d) == .active ? MenuItem(title: "Pause \(name)", action: .pause(d))
                                             : MenuItem(title: "Resume \(name)", action: .resume(d)))
        }
        items.append(.separator)
        let all = devicesInUse.map { $0 == .camera ? "Camera" : "Microphone" }.joined(separator: " and ")
        items.append(MenuItem(title: "Stop Using \(all)", action: .stop))
        if !site.isEmpty {
            items.append(MenuItem(title: "Stop and Don\u{2019}t Allow on \u{201C}\(site)\u{201D}", action: .stopAndRevoke))
        }
        return items
    }

    /// The state each device should be set to for `action` (nil: leave it).
    public func target(of action: Action) -> (camera: CaptureState?, microphone: CaptureState?) {
        func only(_ d: MediaDevice, _ s: CaptureState) -> (CaptureState?, CaptureState?) {
            // Pause/resume never opens a device that isn't open.
            guard state(d) != .none else { return (nil, nil) }
            return d == .camera ? (s, nil) : (nil, s)
        }
        switch action {
        case .pause(let d): return only(d, .paused)
        case .resume(let d): return only(d, .active)
        case .stop, .stopAndRevoke:
            return (camera == .none ? nil : CaptureState.none, microphone == .none ? nil : CaptureState.none)
        }
    }
}
