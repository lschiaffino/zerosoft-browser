import BrowserCore
import Foundation

/// HTTPS-only helpers. `defaults write ZeroBrowser httpsOnly -bool false`
/// turns the mode off (WebKit still upgrades hosts it knows support HTTPS).
enum HTTPSOnly {
    static var enabledByUser: Bool { BrowserSettings.isOn(.httpsOnly, in: AppSettings.defaults) }

    static func shouldOfferHTTP(after error: Error) -> Bool {
        let e = error as NSError
        return HTTPSOnlyPolicy.shouldOfferHTTP(afterErrorDomain: e.domain, code: e.code)
    }
}

/// A window's site exceptions (HTTP, pop-ups, downloads), memory only. Normal
/// windows share `shared`; each private window owns a copy made when it opens
/// (`SiteExceptions.forPrivateWindow`), handed to its tabs and downloads like
/// its data store, and dropped with it.
final class SiteExceptionStore {
    static let shared = SiteExceptionStore(SiteExceptions(https: HTTPSOnlyPolicy(enabled: HTTPSOnly.enabledByUser)))

    var value: SiteExceptions
    let isPrivate: Bool

    private init(_ value: SiteExceptions, isPrivate: Bool = false) {
        self.value = value
        self.isPrivate = isPrivate
    }

    /// For a new private window.
    static func privateCopy() -> SiteExceptionStore {
        SiteExceptionStore(shared.value.forPrivateWindow(), isPrivate: true)
    }

    var https: HTTPSOnlyPolicy {
        get { value.https }
        set { value.https = newValue }
    }

    var popups: PopupExceptions {
        get { value.popups }
        set { value.popups = newValue }
    }

    var downloads: DownloadConsent {
        get { value.downloads }
        set { value.downloads = newValue }
    }

    var autoplay: AutoplayExceptions {
        get { value.autoplay }
        set { value.autoplay = newValue }
    }

    var media: MediaConsent {
        get { value.media }
        set { value.media = newValue }
    }

    var location: LocationConsent {
        get { value.location }
        set { value.location = newValue }
    }

    var blocking: BlockingExceptions {
        get { value.blocking }
        set { value.blocking = newValue }
    }
}
