import Foundation

/// What the address bar says about the current page's connection. Safari and
/// Chrome show "Not Secure" for plain http; we also say when an https page
/// pulled something over http ("mixed") and when the user allowed http for a
/// host (HTTPS-only exception), so that exception never goes unnoticed.
public enum SiteSecurity: Equatable, Sendable {
    /// Start page, about:blank, nothing loaded: no indicator.
    case none
    /// https, and every subresource so far came over TLS.
    case secure
    /// https page that loaded something over http.
    case mixed
    /// http to a public host, or a page with no verifiable address (data:).
    case notSecure(allowedByException: Bool)
    /// http to this Mac or the local network (exempt from HTTPS-only).
    case localHTTP
    /// file:// page from this Mac.
    case file

    /// `hasOnlySecureContent`: WKWebView's flag, nil when unknown (asleep tab).
    /// `httpExceptions`: hosts the user allowed over http this session.
    public static func classify(url: URL?, hasOnlySecureContent: Bool?, httpExceptions: Set<String> = []) -> SiteSecurity {
        guard let url, let scheme = url.scheme?.lowercased() else { return .none }
        switch scheme {
        case "https":
            return hasOnlySecureContent == false ? .mixed : .secure
        case "http":
            let host = (url.host ?? "").lowercased()
            if HTTPSOnlyPolicy.isLocal(host) { return .localHTTP }
            return .notSecure(allowedByException: httpExceptions.contains(host))
        case "blob":
            // blob:https://site/uuid — judged by the origin that created it.
            let inner = URL(string: String(url.absoluteString.dropFirst("blob:".count)))
            // Opaque origins (blob:null/…) and nested blobs: nothing to verify.
            guard let inner, let s = inner.scheme?.lowercased(), s == "https" || s == "http" else {
                return .notSecure(allowedByException: false)
            }
            return classify(url: inner, hasOnlySecureContent: hasOnlySecureContent, httpExceptions: httpExceptions)
        case "file":
            return .file
        case "about":
            return .none
        default:
            // data:, javascript: and unknown schemes: nothing the user can verify.
            return .notSecure(allowedByException: false)
        }
    }

    /// Host shown to the user (and revoked): blob: URLs use their origin's host.
    public static func displayHost(for url: URL?) -> String {
        guard let url else { return "" }
        if url.scheme?.lowercased() == "blob" {
            return URL(string: String(url.absoluteString.dropFirst("blob:".count)))?.host?.lowercased() ?? ""
        }
        return url.host?.lowercased() ?? ""
    }

    /// VoiceOver label and tooltip for the address bar button.
    public var accessibilityLabel: String {
        switch self {
        case .none: return "Site information"
        case .secure: return "Secure connection"
        case .mixed: return "Partly insecure connection"
        case .notSecure: return "Not Secure"
        case .localHTTP: return "Local connection, not encrypted"
        case .file: return "Local file"
        }
    }

    /// SF Symbol for the address bar button (nil = no button).
    public var symbol: String? {
        switch self {
        case .none: return nil
        case .secure: return "lock.fill"
        case .mixed: return "lock.slash"
        case .notSecure: return "exclamationmark.triangle.fill"
        case .localHTTP: return "info.circle"
        case .file: return "doc"
        }
    }

    /// Short text next to the symbol (Safari style), only when it matters.
    public var badge: String? {
        switch self {
        case .notSecure: return "Not Secure"
        default: return nil
        }
    }

    public var isWarning: Bool {
        switch self {
        case .mixed, .notSecure: return true
        default: return false
        }
    }

    /// Headline and explanation for the site info popover.
    public func headline(host: String) -> String {
        switch self {
        case .none: return ""
        case .secure: return "Connection to \(host) is secure"
        case .mixed: return "Parts of \(host) are not secure"
        case .notSecure: return host.isEmpty ? "This page is not secure" : "Connection to \(host) is not secure"
        case .localHTTP: return "Local connection to \(host)"
        case .file: return "File on this Mac"
        }
    }

    public func detail(host: String) -> String {
        switch self {
        case .none: return ""
        case .secure:
            return "The page and everything it loaded came over an encrypted connection with a valid certificate."
        case .mixed:
            return "The page is encrypted, but it loaded some content over plain http. That content could be read or changed on the network."
        case .notSecure(let allowed):
            if host.isEmpty { return "This page has no web address that can be verified. Don't enter passwords or payment details." }
            let base = "Anyone on the network can read or change what you send and receive. Don't enter passwords or payment details."
            return allowed ? base + " You allowed http for \(host) until you quit." : base
        case .localHTTP:
            return "This page is on this Mac or your local network. It is not encrypted, so only use it on networks you trust."
        case .file:
            return "This page was opened from a file on this Mac."
        }
    }
}
