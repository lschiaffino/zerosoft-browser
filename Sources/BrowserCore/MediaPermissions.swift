import Foundation

/// Camera and microphone access for pages (`getUserMedia`).
///
/// - Only the tab in front may ask; a background tab is refused without a
///   question, so a hidden tab can't put a camera prompt over the page you
///   are looking at.
/// - The question names the frame that asks, and for an embedded frame the
///   page it sits on. An answer is kept for that pair only: allowing a
///   video widget on one site doesn't allow it on every site embedding it.
/// - Each device is its own answer: allowing the camera doesn't allow the
///   microphone.
/// - A refusal lasts for the tab until you type an address, and a tab gets
///   at most `maxQuestionsPerPage` questions until then, so a page can't nag
///   you into Allow.
/// - Frames without a host (sandboxed, `data:`) and non-secure frames are
///   refused (WebKit requires a secure context too).
public enum MediaDevice: String, Sendable, CaseIterable {
    case camera, microphone
}

/// What a request asks for, as WebKit reports it.
public struct MediaRequestKind: Equatable, Sendable {
    public let devices: Set<MediaDevice>
    public init(_ devices: Set<MediaDevice>) { self.devices = devices }
    public static let camera = MediaRequestKind([.camera])
    public static let microphone = MediaRequestKind([.microphone])
    public static let cameraAndMicrophone = MediaRequestKind([.camera, .microphone])

    /// "camera", "microphone", "camera and microphone".
    public var label: String {
        switch (devices.contains(.camera), devices.contains(.microphone)) {
        case (true, true): return "camera and microphone"
        case (true, false): return "camera"
        default: return "microphone"
        }
    }
}

/// A site as these answers key it: lowercased host without trailing dots,
/// plus the port when it isn't the scheme's default (two apps on
/// `localhost:3000` and `localhost:8080` are different sites).
public enum MediaSite {
    public static func key(scheme: String?, host: String?, port: Int?) -> String {
        var h = (host ?? "").lowercased()
        while h.hasSuffix(".") { h.removeLast() }
        // WebKit's origins and URL.host disagree on IPv6 brackets.
        if h.hasPrefix("["), h.hasSuffix("]") { h = String(h.dropFirst().dropLast()) }
        guard !h.isEmpty else { return "" }
        let s = (scheme ?? "").lowercased()
        if let port, port > 0, !(s == "https" && port == 443), !(s == "http" && port == 80) {
            return h.contains(":") ? "[\(h)]:\(port)" : "\(h):\(port)"
        }
        return h
    }

    public static func key(_ url: URL?) -> String {
        key(scheme: url?.scheme, host: url?.host, port: url?.port)
    }
}

/// Grants the user made, until quit (memory only), for one set of windows:
/// normal windows share one, each private window has its own.
public struct MediaConsent: Sendable {
    /// "frame site|top site" → devices allowed.
    private var allowed: [String: Set<MediaDevice>] = [:]

    public init() {}

    static func pair(frame: String, top: String) -> String { "\(frame)|\(top)" }

    public func isAllowed(frame: String, top: String, kind: MediaRequestKind) -> Bool {
        guard !frame.isEmpty, !top.isEmpty else { return false }
        return kind.devices.isSubset(of: allowed[Self.pair(frame: frame, top: top)] ?? [])
    }

    public mutating func allow(frame: String, top: String, kind: MediaRequestKind) {
        guard !frame.isEmpty, !top.isEmpty else { return }
        allowed[Self.pair(frame: frame, top: top), default: []].formUnion(kind.devices)
    }

    /// Devices allowed for frames on `top` (the page you are on), any frame.
    public func allowedDevices(onTop top: String) -> Set<MediaDevice> {
        allowed.reduce(into: Set<MediaDevice>()) { acc, e in
            if e.key.hasSuffix("|\(top)") { acc.formUnion(e.value) }
        }
    }

    /// Forgets every grant for frames on `top`.
    public mutating func revoke(onTop top: String) {
        allowed = allowed.filter { !$0.key.hasSuffix("|\(top)") }
    }

    public var isEmpty: Bool { allowed.isEmpty }
}

/// One tab's refusals and question count, reset when you type an address.
/// The count is per top site too, but only the user refills it: questions
/// spent on one site don't silence a call site you click through to later
/// in the same tab, while a page that sends the tab on to another site by
/// itself (script, meta refresh, redirect chain) keeps its count, so a
/// chain of throwaway sites gets `maxQuestionsPerPage` questions in all.
public struct MediaTabState: Sendable {
    public static let maxQuestionsPerPage = 3
    public private(set) var questionsThisPage = 0
    private var countedSite = ""
    private var refused: [String: Set<MediaDevice>] = [:]

    public init() {}

    /// A page committed in the tab. `byUser`: the user started the
    /// navigation (a real click or key press, an address typed, the
    /// browser's Back/Forward). A new top site starts a new count only then
    /// (refusals stay either way).
    public mutating func committed(top: String, byUser: Bool) {
        guard top != countedSite else { return }
        countedSite = top
        if byUser { questionsThisPage = 0 }
    }

    public mutating func didAsk() { questionsThisPage += 1 }

    public mutating func refuse(frame: String, top: String, kind: MediaRequestKind) {
        refused[MediaConsent.pair(frame: frame, top: top), default: []].formUnion(kind.devices)
    }

    /// Refused if any requested device was refused for this pair.
    public func wasRefused(frame: String, top: String, kind: MediaRequestKind) -> Bool {
        !kind.devices.isDisjoint(with: refused[MediaConsent.pair(frame: frame, top: top)] ?? [])
    }

    public mutating func userNavigated() { self = MediaTabState() }
}

public enum MediaPermissionPolicy {
    public enum Decision: Equatable, Sendable {
        case grant
        case ask
        case deny(Reason)
    }

    public enum Reason: Equatable, Sendable {
        case noSite, notSecure, backgroundTab, busy, refusedBefore, tooManyQuestions
    }

    /// Refusals that only mean "not now": the tab is in the background or
    /// another sheet is up. WebKit keeps a refusal for the page's whole
    /// life, so the site's button would stay broken until a reload; the
    /// request waits instead (one per tab) and is asked when the tab can
    /// show it, as Chrome does. Every other reason is a real refusal.
    public static func waitsToAsk(_ reason: Reason) -> Bool {
        reason == .backgroundTab || reason == .busy
    }

    /// - frameScheme / frameSite: the asking frame's origin (`MediaSite.key`).
    /// - topSite: the tab's committed page.
    /// - isFrontTab: the tab is its window's current tab and the window is on screen.
    /// - busy: the window already shows a sheet or dialog.
    /// - thisPage: grants from Allow This Time, kept by the tab for the page
    ///   on screen only (a new main-frame commit forgets them).
    public static func decide(frameScheme: String?, frameSite: String, topSite: String, kind: MediaRequestKind,
                              isFrontTab: Bool, busy: Bool, consent: MediaConsent, tab: MediaTabState,
                              thisPage: MediaConsent = MediaConsent()) -> Decision {
        guard !frameSite.isEmpty, !topSite.isEmpty else { return .deny(.noSite) }
        let scheme = (frameScheme ?? "").lowercased()
        guard scheme == "https" || (scheme == "http" && isLoopback(hostPart(frameSite))) else { return .deny(.notSecure) }
        guard isFrontTab else { return .deny(.backgroundTab) }
        if consent.isAllowed(frame: frameSite, top: topSite, kind: kind) { return .grant }
        if thisPage.isAllowed(frame: frameSite, top: topSite, kind: kind) { return .grant }
        if tab.wasRefused(frame: frameSite, top: topSite, kind: kind) { return .deny(.refusedBefore) }
        guard !busy else { return .deny(.busy) }
        guard tab.questionsThisPage < MediaTabState.maxQuestionsPerPage else { return .deny(.tooManyQuestions) }
        return .ask
    }

    /// Plain http counts as secure only on this Mac (what browsers treat as
    /// a secure context): not .local or LAN names, which anyone on the
    /// network can answer for.
    static func isLoopback(_ host: String) -> Bool {
        if host == "localhost" || host.hasSuffix(".localhost") || host == "::1" { return true }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts[0] == "127" && parts.allSatisfy { UInt8($0) != nil }
    }

    /// The host of a site key, without the port.
    static func hostPart(_ site: String) -> String {
        if site.hasPrefix("["), let end = site.firstIndex(of: "]") {
            return String(site[site.index(after: site.startIndex)..<end])
        }
        if site.filter({ $0 == ":" }).count == 1, let i = site.lastIndex(of: ":") { return String(site[..<i]) }
        return site
    }

    /// The question's buttons, in `NSAlert` order: the first is the default
    /// (Return), so a key press or a click the page times can't grant.
    /// Allow This Time keeps the grant for the page on screen only (Chrome's
    /// "Allow this time"); Allow keeps it until quit.
    public enum Answer: Equatable, Sendable {
        case dontAllow, allowThisTime, allow
        public static let inAlertOrder: [Answer] = [.dontAllow, .allowThisTime, .allow]
        public var title: String {
            switch self {
            case .dontAllow: return "Don\u{2019}t Allow"
            case .allowThisTime: return "Allow This Time"
            case .allow: return "Allow"
            }
        }
        /// The answer for an `NSAlert` response (1000 = first button); nil
        /// when the sheet went away without one (tab switch, close, navigation).
        public static func forResponse(_ raw: Int) -> Answer? {
            let i = raw - 1000
            return inAlertOrder.indices.contains(i) ? inAlertOrder[i] : nil
        }
    }

    /// How long each answer lasts, for the question's detail text.
    public static func lasts(isPrivate: Bool) -> String {
        let until = isPrivate ? "until you close this private window" : "until you quit"
        return "Allow This Time lasts while this page is open; Allow lasts \(until). "
            + "Don\u{2019}t Allow lasts for this tab until you type an address."
    }

    /// Site info's line for the camera/microphone grants on the page's site:
    /// `remembered` (Allow, until quit) and `thisPage` (Allow This Time, this
    /// tab's page). Nil when neither has any. A page grant is never covered
    /// by a remembered one (it was asked because none covered its frame),
    /// so both are named even for the same device (two frames).
    public static func allowedNote(remembered: Set<MediaDevice>, thisPage: Set<MediaDevice>, isPrivate: Bool) -> String? {
        let until = isPrivate ? "until you close this private window" : "until you quit"
        let name = { (d: Set<MediaDevice>) -> String in
            let l = MediaRequestKind(d).label
            return l.prefix(1).uppercased() + l.dropFirst()
        }
        var parts: [String] = []
        if !remembered.isEmpty { parts.append("\(name(remembered)): allowed \(until).") }
        if !thisPage.isEmpty { parts.append("\(name(thisPage)): allowed while this page is open.") }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// The sheet's title. The frame is named, and for an embedded frame on
    /// another site the page too.
    public static func title(frameSite: String, topSite: String, kind: MediaRequestKind) -> String {
        if frameSite == topSite {
            return "Allow \u{201C}\(frameSite)\u{201D} to use your \(kind.label)?"
        }
        return "Allow \u{201C}\(frameSite)\u{201D}, embedded in \u{201C}\(topSite)\u{201D}, to use your \(kind.label)?"
    }
}
