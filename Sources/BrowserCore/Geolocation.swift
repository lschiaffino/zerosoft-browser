import Foundation

/// Location for pages (`navigator.geolocation`: a map's "use my location").
/// Same rules as the camera and microphone (`MediaPermissionPolicy`):
///
/// - Only the tab in front may ask, and only one question at a time.
/// - The question names the frame that asks, and for an embedded frame the
///   page it sits on. An answer is kept for that pair only, until quit (a
///   private window keeps its own and starts with none).
/// - A refusal lasts for the tab until you type an address; location
///   questions count toward the tab's `MediaTabState.maxQuestionsPerPage`,
///   so a page can't switch between camera and location to nag you.
/// - Secure frames only (https, or http on this Mac), as WebKit requires.
/// - The site gets a position only after you allow it here; macOS then asks
///   once whether the browser itself may use Location Services.
public struct LocationConsent: Sendable {
    /// "frame site|top site" pairs allowed.
    private var allowed: Set<String> = []

    public init() {}

    public func isAllowed(frame: String, top: String) -> Bool {
        guard !frame.isEmpty, !top.isEmpty else { return false }
        return allowed.contains(MediaConsent.pair(frame: frame, top: top))
    }

    public mutating func allow(frame: String, top: String) {
        guard !frame.isEmpty, !top.isEmpty else { return }
        allowed.insert(MediaConsent.pair(frame: frame, top: top))
    }

    /// Any frame on `top` (the page you are on) is allowed.
    public func isAllowed(onTop top: String) -> Bool {
        !top.isEmpty && allowed.contains { $0.hasSuffix("|\(top)") }
    }

    /// Forgets every grant for frames on `top`.
    public mutating func revoke(onTop top: String) {
        allowed = allowed.filter { !$0.hasSuffix("|\(top)") }
    }

    public var isEmpty: Bool { allowed.isEmpty }
}

/// One tab's location refusals, reset when you type an address.
public struct LocationTabState: Sendable {
    private var refused: Set<String> = []

    public init() {}

    public mutating func refuse(frame: String, top: String) { refused.insert(MediaConsent.pair(frame: frame, top: top)) }

    public func wasRefused(frame: String, top: String) -> Bool { refused.contains(MediaConsent.pair(frame: frame, top: top)) }

    public mutating func userNavigated() { self = LocationTabState() }
}

public enum LocationPermissionPolicy {
    /// - frameScheme / frameSite: the asking frame's origin (`MediaSite.key`).
    /// - topSite: the tab's committed page.
    /// - isFrontTab: the tab is its window's current tab and the window is on screen.
    /// - busy: the window already shows a sheet or dialog.
    /// - questions: the tab's question count (`MediaTabState`, shared with camera and microphone).
    /// - thisPage: grants from Allow This Time for the tab's page on screen.
    public static func decide(frameScheme: String?, frameSite: String, topSite: String, isFrontTab: Bool, busy: Bool,
                              consent: LocationConsent, tab: LocationTabState, questions: MediaTabState,
                              thisPage: LocationConsent = LocationConsent()) -> MediaPermissionPolicy.Decision {
        guard !frameSite.isEmpty, !topSite.isEmpty else { return .deny(.noSite) }
        let scheme = (frameScheme ?? "").lowercased()
        guard scheme == "https" || (scheme == "http" && MediaPermissionPolicy.isLoopback(MediaPermissionPolicy.hostPart(frameSite))) else {
            return .deny(.notSecure)
        }
        guard isFrontTab else { return .deny(.backgroundTab) }
        if consent.isAllowed(frame: frameSite, top: topSite) { return .grant }
        if thisPage.isAllowed(frame: frameSite, top: topSite) { return .grant }
        if tab.wasRefused(frame: frameSite, top: topSite) { return .deny(.refusedBefore) }
        guard !busy else { return .deny(.busy) }
        guard questions.questionsThisPage < MediaTabState.maxQuestionsPerPage else { return .deny(.tooManyQuestions) }
        return .ask
    }

    /// The sheet's title: the frame, and for an embedded frame on another site the page too.
    public static func title(frameSite: String, topSite: String) -> String {
        if frameSite == topSite { return "Allow \u{201C}\(frameSite)\u{201D} to use your location?" }
        return "Allow \u{201C}\(frameSite)\u{201D}, embedded in \u{201C}\(topSite)\u{201D}, to use your location?"
    }

    public static func detail(isPrivate: Bool) -> String {
        "The site can see where you are while it has this page open. " + MediaPermissionPolicy.lasts(isPrivate: isPrivate)
    }

    /// Site info's line for the location grant on the page's site, nil if none.
    public static func allowedNote(remembered: Bool, thisPage: Bool, isPrivate: Bool) -> String? {
        if remembered { return "Location: allowed \(isPrivate ? "until you close this private window" : "until you quit")." }
        return thisPage ? "Location: allowed while this page is open." : nil
    }
}
