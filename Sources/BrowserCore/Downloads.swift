import Foundation

/// File naming and policy for downloads. Pure logic, unit-tested; the app
/// side (WKDownload, quarantine, UI) is in `DownloadManager`.
public enum DownloadNaming {
    public static let maxNameBytes = 200

    /// A safe file name from what the site suggested (Content-Disposition,
    /// `<a download>`) or the URL: one path component, no hidden-file dot, no
    /// control, bidi or invisible characters (so "invoice\u{202E}fdp.app" can't
    /// pose as a PDF), no characters Finder or the shell treat specially, and
    /// capped in length with the extension kept.
    public static func sanitize(_ suggested: String?, url: URL?) -> String {
        // The site's suggestion, else the URL's last path component, else "<host> download".
        for candidate in [suggested, url?.lastPathComponent] {
            if let c = candidate, let name = clean(c) { return capped(name) }
        }
        return capped(url?.host.map { $0 + " download" } ?? "download")
    }

    static func clean(_ raw: String) -> String? {
        var name = raw.removingPercentEncoding ?? raw
        // Only the last path component: "../../x" and "a\\b" can't escape.
        if let last = name.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last { name = String(last) } else { name = "" }
        var out = String.UnicodeScalarView()
        var lastWasSpace = false
        for s in name.unicodeScalars {
            if isBanned(s) { continue }
            // Runs of spaces collapse: "invoice.pdf      .command" can't push
            // the real extension out of sight in a truncated list.
            let space = s.properties.isWhitespace
            if space { if lastWasSpace { continue }; out.append(" "); lastWasSpace = true; continue }
            lastWasSpace = false
            out.append(s == ":" ? "-" : s)
        }
        name = String(out)
        // Repeated until stable: ". .bashrc" must not end up as ".bashrc".
        var previous = ""
        while name != previous {
            previous = name
            name = name.trimmingCharacters(in: .whitespaces)
            while name.hasPrefix(".") || name.hasPrefix("-") { name.removeFirst() }
            while name.hasSuffix(".") { name.removeLast() }
        }
        return name.isEmpty ? nil : name
    }

    /// Controls, every invisible formatting character (bidi marks and
    /// overrides, zero-width, soft hyphen, tag characters: Unicode Cf),
    /// line/paragraph separators, and invisible "filler" letters.
    static func isBanned(_ c: Unicode.Scalar) -> Bool {
        switch c.properties.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator, .unassigned, .privateUse, .surrogate: return true
        default: break
        }
        switch c.value {
        case 0x115F, 0x1160, 0x180E, 0x3164, 0xFFA0, 0x2800: return true
        default: return false
        }
    }

    /// Splits "archive.tar.gz" into ("archive", ".tar.gz"); "README" into ("README", "").
    public static func split(_ name: String) -> (base: String, ext: String) {
        let lower = name.lowercased()
        for double in [".tar.gz", ".tar.bz2", ".tar.xz", ".tar.zst"] where lower.hasSuffix(double) && lower.count > double.count {
            return (String(name.dropLast(double.count)), String(name.suffix(double.count)))
        }
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return (name, "") }
        let ext = String(name[dot...])
        // "Version 2.0 notes" has no real extension.
        guard ext.count <= 12, !ext.contains(" ") else { return (name, "") }
        return (String(name[..<dot]), ext)
    }

    static func capped(_ name: String) -> String {
        guard name.utf8.count > maxNameBytes else { return name }
        let (base, ext) = split(name)
        var b = base
        while b.utf8.count + ext.utf8.count > maxNameBytes, !b.isEmpty { b.removeLast() }
        return b.isEmpty ? String(name.prefix(50)) : b + ext
    }

    /// "report.pdf", then "report 2.pdf", "report 3.pdf"… (Safari's style);
    /// never an existing name, so nothing is overwritten.
    public static func unique(_ name: String, exists: (String) -> Bool) -> String {
        guard exists(name) else { return name }
        let (base, ext) = split(name)
        for i in 2...9_999 {
            let candidate = "\(base) \(i)\(ext)"
            if !exists(candidate) { return candidate }
        }
        return "\(base) \(UUID().uuidString)\(ext)"
    }
}

/// Safari-style per-site download consent: the first download a site starts
/// asks "Allow downloads on host?". Kept in memory until quit. A site the
/// user refused is not asked again (its downloads are dropped), so a page
/// can't nag its way to "Allow".
public struct DownloadConsent: Sendable {
    public enum Decision: Equatable, Sendable { case allow, deny, ask }
    private var allowed: Set<String> = []
    private var denied: Set<String> = []

    public init() {}

    /// Normalized site key: lowercased host without a trailing dot
    /// ("Evil.com." and "evil.com" are one site). "" for pages without a host.
    public static func normalize(_ host: String?) -> String {
        var h = (host ?? "").lowercased()
        while h.hasSuffix(".") { h.removeLast() }
        return h
    }

    /// Key for a download's origin: the frame or page that started it, else
    /// the file's own host.
    public static func site(page: URL?, file: URL?) -> String {
        normalize(page?.host ?? file?.host)
    }

    /// Last two labels ("a1.evil.com" → "evil.com"); an IP stays whole. Used
    /// only for refusals, so one "Don't Allow" covers a site's subdomains
    /// (never for grants: "co.uk" must not be allowed wholesale).
    static func refusalKey(_ site: String) -> String {
        if site.contains(":") || site.split(separator: ".").allSatisfy({ $0.allSatisfy(\.isNumber) }) { return site }
        let labels = site.split(separator: ".")
        return labels.count <= 2 ? site : labels.suffix(2).joined(separator: ".")
    }

    public func decide(site: String) -> Decision {
        let s = Self.normalize(site)
        if denied.contains(s) || denied.contains(Self.refusalKey(s)) { return .deny }
        if allowed.contains(s) { return .allow }
        return .ask
    }

    public mutating func allow(_ site: String) {
        let s = Self.normalize(site)
        allowed.insert(s); denied.remove(s); denied.remove(Self.refusalKey(s))
    }

    public mutating func deny(_ site: String) {
        let s = Self.normalize(site)
        denied.insert(s); denied.insert(Self.refusalKey(s)); allowed.remove(s)
    }
}
