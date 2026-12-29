import Foundation

/// `https://paypal.com@evil.com/` opens evil.com: the part before `@` is a
/// user name (and maybe a password), but people read the address left to
/// right and take it for the site. The Guidelines for Secure URL Display say
/// to hide it where the user decides whether to trust a page; Chrome hides
/// it, Firefox used to ask. We do both: the address bar, tab tooltips and the
/// window title never show it, and a top-level load of such an address asks
/// first (native sheet; "Go Back" is the default).
public enum URLUserInfo {
    /// True if `url` carries `user@`, `user:password@` or even a bare `@`
    /// before its host.
    public static func has(_ url: URL?) -> Bool {
        guard let url else { return false }
        if url.user != nil || url.password != nil { return true }
        guard let c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return false }
        return c.percentEncodedUser != nil || c.percentEncodedPassword != nil
    }

    /// The address as shown to the user: no `user:password@`. Everything
    /// else (path, query, fragment) as WebKit has it.
    public static func displayString(_ url: URL) -> String {
        guard has(url) else { return url.absoluteString }
        if var c = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            c.percentEncodedUser = nil
            c.percentEncodedPassword = nil
            if let s = c.string, !authority(of: s).contains("@") { return s }
        }
        // Can't rebuild it safely: the scheme and host only, never the user part.
        let host = url.host ?? ""
        return "\(url.scheme ?? "https")://\(host.contains(":") ? "[\(host)]" : host)\(url.port.map { ":\($0)" } ?? "")/"
    }

    /// Whether a top-level navigation to `target` must ask first. Not when
    /// the tab is already on the same site with the very same user info (an
    /// intranet page's relative links carry it), and only for web pages.
    public static func needsConfirmation(to target: URL, from current: URL?) -> Bool {
        guard has(target), let scheme = target.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return false }
        guard let current, has(current),
              let t = URLComponents(url: target, resolvingAgainstBaseURL: false),
              let c = URLComponents(url: current, resolvingAgainstBaseURL: false) else { return true }
        return !(c.scheme?.lowercased() == scheme
                 && c.host?.lowercased() == t.host?.lowercased()
                 && effectivePort(c) == effectivePort(t)
                 && c.percentEncodedUser == t.percentEncodedUser
                 && c.percentEncodedPassword == t.percentEncodedPassword)
    }

    /// The user name to quote in the question: decoded (`paypal%2Ecom` reads
    /// as `paypal.com`, the way it fools people), with invisible and
    /// direction-changing characters removed, and capped so a long one
    /// can't push the real site out of the sheet. Never the password.
    public static func userName(of url: URL) -> String {
        let raw = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedUser ?? url.user ?? ""
        let decoded = raw.removingPercentEncoding ?? raw
        let visible = decoded.unicodeScalars.filter { s in
            switch s.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator: return false
            default: return true
            }
        }
        // Capped in scalars, not characters: one "character" can stack
        // thousands of combining marks.
        guard visible.count > maxUserNameLength else { return String(String.UnicodeScalarView(visible)) }
        return String(String.UnicodeScalarView(visible.prefix(maxUserNameLength))) + "…"
    }

    public static let maxUserNameLength = 60

    /// The sheet's text: the real site in the title, the user name explained.
    /// The site as named in the sheet: IPv6 addresses in brackets, as in the address bar.
    public static func displayHost(_ url: URL) -> String? {
        guard let h = url.host, !h.isEmpty else { return nil }
        return h.contains(":") ? "[\(h)]" : HostDisplay.displayHost(h)
    }

    public static func question(for url: URL) -> (title: String, detail: String) {
        let host = displayHost(url) ?? "an unknown site"
        let user = userName(of: url)
        let name = user.isEmpty ? "" : " (“\(user)”)"
        return ("This address opens \(host)",
                "The text before “@”\(name) is a user name sent to \(host), not the site you are visiting. "
                + "Addresses written this way are a common phishing trick. Only continue if you trust \(host).")
    }

    private static func effectivePort(_ c: URLComponents) -> Int? {
        c.port ?? (c.scheme?.lowercased() == "https" ? 443 : c.scheme?.lowercased() == "http" ? 80 : nil)
    }

    /// The `//…` authority of an absolute URL string.
    private static func authority(of s: String) -> Substring {
        guard let r = s.range(of: "://") else { return "" }
        let rest = s[r.upperBound...]
        return rest.prefix { $0 != "/" && $0 != "?" && $0 != "#" }
    }
}
