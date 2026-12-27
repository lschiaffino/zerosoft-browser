import Foundation

/// HTTPS-only mode: every top-level http:// navigation to a public host is
/// retried as https://. If the secure attempt fails (no TLS, bad certificate,
/// or the server redirects back to http), the user is asked before anything is
/// sent in the clear. Local hosts (localhost, private IPs, .local, single-label
/// intranet names) are exempt, like Chrome's HTTPS-by-default.
public struct HTTPSOnlyPolicy: Sendable {
    public enum Decision: Equatable, Sendable {
        /// Let the navigation through unchanged.
        case allow
        /// Cancel it and load this https:// URL instead.
        case upgrade(URL)
        /// The https attempt for this host just bounced back to http (a
        /// downgrade redirect): stop and ask the user.
        case ask(URL)
    }

    public var enabled: Bool
    /// Hosts the user allowed over http for this app session (memory only).
    public private(set) var exceptions: Set<String> = []

    public init(enabled: Bool = true) { self.enabled = enabled }

    public mutating func allowHTTP(for host: String) {
        exceptions.insert(host.lowercased())
    }

    /// Undo "Continue" from the site info popover.
    public mutating func revokeHTTP(for host: String) {
        exceptions.remove(host.lowercased())
    }

    public func isAllowedOverHTTP(_ host: String) -> Bool {
        exceptions.contains(host.lowercased())
    }

    /// `upgrading`: hosts this tab is currently trying over https (set by the
    /// caller after an `.upgrade`, cleared when a page finishes or fails).
    public func decide(_ url: URL, upgrading: Set<String>) -> Decision {
        guard enabled, url.scheme?.lowercased() == "http", let host = url.host?.lowercased(), !host.isEmpty else { return .allow }
        if Self.isLocal(host) || exceptions.contains(host) { return .allow }
        if upgrading.contains(host) { return .ask(url) }
        guard let secure = Self.secureURL(for: url) else { return .allow }
        return .upgrade(secure)
    }

    /// Failures of an https attempt where plain http might work: TLS and
    /// certificate errors, refused or timed-out connections. Not DNS or
    /// offline (http would fail too) and not cancellations (the user or we
    /// navigated away). Only NSURLErrorDomain errors count.
    public static func shouldOfferHTTP(afterErrorDomain domain: String, code: Int) -> Bool {
        guard domain == NSURLErrorDomain else { return false }
        let noFallback: Set<Int> = [NSURLErrorCancelled, NSURLErrorCannotFindHost, NSURLErrorNotConnectedToInternet,
                                    NSURLErrorDNSLookupFailed, NSURLErrorDataNotAllowed, NSURLErrorInternationalRoamingOff]
        return !noFallback.contains(code)
    }

    /// Status codes on the https attempt that mean "this host's HTTPS is
    /// broken" rather than "this page has an error": 421 Misdirected Request
    /// (TLS terminates but the vhost isn't served) and Cloudflare's 525/526
    /// (origin TLS failure). A normal 404/401/503 is shown as is: treating it
    /// as "no HTTPS" would let any page aim the http question at any host.
    public static func isBrokenHTTPSStatus(_ code: Int) -> Bool { [421, 525, 526].contains(code) }

    /// Methods that are re-issued over https as is. Anything else (a form
    /// POST to an http URL) is not resent silently: the user is asked first.
    public static func canUpgradeSilently(method: String?) -> Bool {
        ["GET", "HEAD"].contains((method ?? "GET").uppercased())
    }

    /// Same URL over https; the default http port (80) is dropped, any other
    /// explicit port is kept.
    public static func secureURL(for url: URL) -> URL? {
        guard var c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        c.scheme = "https"
        if c.port == 80 { c.port = nil }
        return c.url
    }

    /// Hosts never upgraded: loopback, private and link-local IPv4/IPv6,
    /// mDNS (.local), .localhost/.internal/.home.arpa/.lan, single-label names.
    public static func isLocal(_ rawHost: String) -> Bool {
        var host = rawHost.lowercased()
        if host.hasPrefix("[") && host.hasSuffix("]") { host = String(host.dropFirst().dropLast()) }
        if host.hasSuffix(".") { host.removeLast() }
        if host == "localhost" { return true }
        for suffix in [".localhost", ".local", ".internal", ".home.arpa", ".lan"] where host.hasSuffix(suffix) { return true }
        if let v4 = ipv4(host) {
            switch (v4[0], v4[1]) {
            case (127, _), (10, _), (192, 168), (169, 254), (0, _): return true
            case (172, 16...31): return true
            // 100.64/10 (carrier-grade NAT) is NOT exempt: it crosses the ISP's network.
            default: return false
            }
        }
        if host.contains(":") { // IPv6
            return host == "::1" || host.hasPrefix("fe80:") || host.hasPrefix("fc") || host.hasPrefix("fd")
        }
        return !host.contains(".") // intranet single-label name
    }

    private static func ipv4(_ host: String) -> [Int]? {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        let nums = parts.compactMap { p -> Int? in
            guard !p.isEmpty, p.allSatisfy(\.isASCII), p.allSatisfy(\.isNumber), let n = Int(p), n <= 255 else { return nil }
            return n
        }
        return nums.count == 4 ? nums : nil
    }
}

/// Per-tab limit on the "insecure site" question, so a page can't nag the
/// user into clicking Continue by navigating to http URLs in a loop: a host
/// declined once is never asked about again in that tab, and after
/// `maxDeclines` declines the tab stops asking at all (http stays blocked).
public struct HTTPPromptGate: Sendable {
    public static let maxDeclines = 3
    public private(set) var declinedHosts: Set<String> = []

    public init() {}

    public func shouldAsk(host: String) -> Bool {
        declinedHosts.count < Self.maxDeclines && !declinedHosts.contains(host.lowercased())
    }

    public mutating func declined(host: String) { declinedHosts.insert(host.lowercased()) }
}
