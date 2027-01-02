import Foundation

/// The per-site answers the user gave until quit (memory only): sites
/// allowed over plain http, sites allowed to open pop-ups, which sites
/// may download files, which may use the camera, microphone or location, and where
/// built-in blocking is off.
///
/// Normal windows share one set. A private window gets its own, made when it
/// opens and gone when it closes: what you allow there never reaches normal
/// windows or other private windows (it would also tell anyone using the
/// Mac which sites you visited privately).
public struct SiteExceptions: Sendable {
    public var https: HTTPSOnlyPolicy
    public var popups: PopupExceptions
    public var downloads: DownloadConsent
    public var media: MediaConsent
    /// Location grants; like the camera, never copied into a private window.
    public var location = LocationConsent()
    public var blocking: BlockingExceptions
    /// Auto-Play choices; copied into a private window.
    public var autoplay = AutoplayExceptions()

    public init(https: HTTPSOnlyPolicy = HTTPSOnlyPolicy(), popups: PopupExceptions = PopupExceptions(),
                downloads: DownloadConsent = DownloadConsent(), media: MediaConsent = MediaConsent(),
                blocking: BlockingExceptions = BlockingExceptions()) {
        self.https = https
        self.popups = popups
        self.downloads = downloads
        self.media = media
        self.blocking = blocking
    }

    /// What a new private window starts with, from the normal windows' set:
    /// - HTTPS-only stays on or off as it is, with no "Continue to HTTP"
    ///   exception: plain http is asked again (Chrome's Incognito starts its
    ///   HTTP allowlist empty too). Asking again is the safe direction.
    /// - Pop-up and download answers are copied, so a site you trust works the
    ///   same; later changes on either side stay on that side.
    /// - Camera, microphone and location grants are not copied: a private
    ///   window asks again before a site can see or hear you or know where you are.
    /// - Blocking starts on everywhere: a site where you turned it off is
    ///   blocked again until you turn it off in the private window too.
    /// - Auto-Play choices are copied, like pop-ups.
    public func forPrivateWindow() -> SiteExceptions {
        var copy = SiteExceptions(https: HTTPSOnlyPolicy(enabled: https.enabled), popups: popups, downloads: downloads,
                                  media: MediaConsent(), blocking: blocking.forPrivateWindow())
        copy.autoplay = autoplay.forPrivateWindow()
        return copy
    }
}
