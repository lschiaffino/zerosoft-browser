import BrowserCore
import Foundation

/// App-wide HTTPS-only state. Exceptions live in memory only and are
/// forgotten on quit. `defaults write ZeroBrowser httpsOnly -bool false`
/// turns the mode off (WebKit still upgrades hosts it knows support HTTPS).
final class HTTPSOnly {
    static let shared = HTTPSOnly()
    var policy = HTTPSOnlyPolicy(enabled: UserDefaults.standard.object(forKey: "httpsOnly") as? Bool ?? true)

    static func shouldOfferHTTP(after error: Error) -> Bool {
        let e = error as NSError
        return HTTPSOnlyPolicy.shouldOfferHTTP(afterErrorDomain: e.domain, code: e.code)
    }
}
