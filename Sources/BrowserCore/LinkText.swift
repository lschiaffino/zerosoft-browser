import Foundation

/// A link whose text is itself an address — "paypal.com",
/// "https://www.chase.com/login" — but that opens another site is the
/// oldest phishing trick in email and web pages alike: people read the
/// text, not the link. No browser checks it on hover; the status bubble
/// does: when the text names a site and the link goes elsewhere, it says
/// "link text says paypal.com".
///
/// Only text that is plainly an address counts: one word, no `@`, with
/// `http(s)://` or `www.` in front or ending in a common top-level domain
/// (so `report.pdf` or `main.rs` never trigger it). Sites compare by
/// registrable domain (`www.paypal.com` and `paypal.com` are the same
/// site), and a big platform's click-logging redirect (Google, Facebook…)
/// is compared by where it leads. The text comes from the page: it is only
/// compared, and what is shown is the normalized host, as the address bar
/// would show it.
public enum LinkText {
    /// Longest link text looked at.
    public static let maxLength = 200

    /// The warning for the bubble, or nil when the text isn't an address or
    /// names the site the link opens.
    public static func mismatch(label: String?, target: URL) -> String? {
        guard let named = namedHost(label), let opens = openedHost(target) else { return nil }
        guard registrable(named) != registrable(opens) else { return nil }
        let shown = HostDisplay.displayHost(named)
        return "link text says \(LinkStatus.cap(shown, 80))"
    }

    /// The host `label` names, in ASCII (`xn--` for international labels),
    /// or nil when it isn't plainly an address.
    static func namedHost(_ label: String?) -> String? {
        guard let label, var text = normalized(label) else { return nil }
        var explicit = false
        for prefix in ["https://", "http://"] where text.lowercased().hasPrefix(prefix) {
            text = String(text.dropFirst(prefix.count))
            explicit = true
        }
        let end = text.firstIndex(where: { "/?#:\\".contains($0) }) ?? text.endIndex
        // `@` in the path is fine (medium.com/@a); before it, it's user info.
        guard !text[..<end].contains("@") else { return nil }
        var host = text[..<end].lowercased()
        if host.hasSuffix(".") { host.removeLast() }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard labels.count >= 2, labels.allSatisfy({ !$0.isEmpty && $0.count <= 63 }),
              labels.allSatisfy({ $0.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" } }),
              let tld = labels.last, tld.allSatisfy(\.isLetter) else { return nil }
        guard explicit || labels.first == "www" || commonTLDs.contains(tld) else { return nil }
        var ascii: [String] = []
        for label in labels {
            if label.unicodeScalars.allSatisfy(\.isASCII) {
                ascii.append(label)
            } else {
                guard let ace = Punycode.encodeLabel(label) else { return nil }
                ascii.append(ace)
            }
        }
        return ascii.joined(separator: ".")
    }

    /// The link text as it reads on screen, or nil when it can't be one
    /// address: invisible and format characters (soft hyphen, zero-width
    /// space) dropped, compatibility forms folded (NFKC: a fullwidth `．`
    /// is a dot), ideographic full stops made dots, surrounding brackets,
    /// quotes and trailing punctuation taken off. Invisible characters and
    /// whitespace around the text never count toward the length cap, so
    /// padding can't push the text out of reach; whitespace inside it means
    /// it isn't one address. One pass, stopping as soon as it can't be one.
    static func normalized(_ label: String) -> String? {
        var scalars = String.UnicodeScalarView()
        var kept = 0
        var ended = false // whitespace after the text
        for u in label.unicodeScalars {
            if u.properties.generalCategory == .format || u.properties.isDefaultIgnorableCodePoint { continue }
            if u.properties.isWhitespace {
                if kept > 0 { ended = true }
                continue
            }
            guard !ended else { return nil }
            kept += 1
            guard kept <= maxLength * 2 else { return nil }
            scalars.append(u == "\u{3002}" || u == "\u{FF61}" ? "." : u)
        }
        guard kept > 0 else { return nil }
        var text = String(scalars).precomposedStringWithCompatibilityMapping
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let wrap = CharacterSet(charactersIn: "()<>[]{}\"'\u{201C}\u{201D}\u{2018}\u{2019}")
        text = text.trimmingCharacters(in: wrap)
        while let last = text.last, ",;!.".contains(last) { text.removeLast() }
        text = text.trimmingCharacters(in: wrap)
        guard !text.isEmpty, text.count <= maxLength, !text.contains(where: \.isWhitespace) else { return nil }
        return text
    }

    /// Sites whose every link goes through their own shortener (a tweet's
    /// `github.com/…` text opens t.co): the text can't be checked there.
    static let platformWrappers: Set<String> = ["t.co", "lnkd.in"]

    /// The host the link really lands on: through known click-logging
    /// redirects (and Outlook Safe Links). Nil for non-web links, for a
    /// platform's own shortener, and for a chain that doesn't end.
    static func openedHost(_ url: URL) -> String? {
        var current = url
        var hops = 0
        while let inner = LinkTracking.redirectTarget(current) ?? safeLinksTarget(current) {
            hops += 1
            guard hops <= 5 else { return nil }
            current = inner
        }
        guard let scheme = current.scheme?.lowercased(), scheme == "http" || scheme == "https",
              var host = current.host?.lowercased(), !host.isEmpty else { return nil }
        if host.hasSuffix(".") { host.removeLast() }
        guard !platformWrappers.contains(host) else { return nil }
        return host
    }

    /// `https://eur01.safelinks.protection.outlook.com/?url=https%3A%2F%2F…`
    /// → the address in `url`, when it is one http(s) address.
    static func safeLinksTarget(_ url: URL) -> URL? {
        guard let host = url.host?.lowercased(), host.hasSuffix(".safelinks.protection.outlook.com"),
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
        let values = items.filter { $0.name.lowercased() == "url" }.compactMap(\.value)
        guard values.count == 1, let inner = URL(string: values[0]),
              let scheme = inner.scheme?.lowercased(), scheme == "http" || scheme == "https", inner.host != nil else { return nil }
        return inner
    }

    /// `login.paypal.co.uk` → `paypal.co.uk`. An IP address is its own site.
    static func registrable(_ host: String) -> String {
        if host.contains(":") || host.split(separator: ".").allSatisfy({ $0.allSatisfy(\.isNumber) }) { return host }
        let labels = host.split(separator: ".").map(String.init)
        let keep = min(labels.count, Lookalike.suffixCount(labels) + 1)
        return labels.suffix(keep).joined(separator: ".")
    }

    /// Top-level domains that make a bare word an address. Country codes
    /// that are also common file extensions (md, py, rs, sh, pl, ps, so,
    /// ts, js…) are left out on purpose.
    static let commonTLDs: Set<String> = [
        "com", "net", "org", "edu", "gov", "mil", "int", "info", "biz", "io", "co", "ai", "app", "dev", "me",
        "xyz", "online", "site", "shop", "store", "tech", "cloud", "bank", "pay",
        "us", "uk", "ca", "de", "fr", "es", "it", "ar", "br", "mx", "cl", "uy", "pe", "au", "nz", "jp", "cn",
        "in", "ru", "nl", "be", "ch", "at", "se", "no", "dk", "fi", "pt", "ie", "tv", "eu", "kr", "za",
    ]
}
