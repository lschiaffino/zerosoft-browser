import Foundation

/// Sites whose name is made to pass for a well-known one: `аpple.com` with a
/// Cyrillic "а", `paypa1.com`, `rnicrosoft.com`, or the real name buried in
/// a longer address (`paypal.com.account-check.xyz`). The address bar
/// already keeps the Unicode ones as `xn--` (`HostDisplay`); this names the
/// site they imitate so the page can say "Did you mean paypal.com?", as
/// Chrome's lookalike warnings do. Everything runs here, on the device: no
/// list lookups leave the machine.
///
/// A host matches if, and only if, it isn't the real site (or one of its
/// subdomains) and either:
/// - its registrable label (the one before the public suffix: `paypa1` in
///   `paypa1.com.ar`) differs from a well-known name but reads the same once
///   lookalike letters, accents and `0 1 rn vv` are folded; or
/// - its labels before the registrable domain, split at hyphens, spell a
///   well-known site's domain (`paypal.com.evil.xyz`, `paypal-com-login.evil.xyz`).
public enum Lookalike {
    public struct Match: Equatable, Sendable {
        /// The well-known name it imitates (`paypal`).
        public let name: String
        /// That site's address (`paypal.com`), if we know which one it is.
        public let site: String?
    }

    public static func match(host rawHost: String) -> Match? { match(host: rawHost, proxied: false) }

    /// The page's site for a tab address: blob: pages count as the site
    /// that made them (`blob:https://paypa1.com/…`).
    public static func match(url: URL) -> Match? {
        let scheme = url.scheme?.lowercased()
        guard scheme == "https" || scheme == "http" || scheme == "blob" else { return nil }
        let host = SiteSecurity.displayHost(for: url)
        return host.isEmpty ? nil : match(host: host)
    }

    static func decode(_ label: String) -> String {
        label.hasPrefix("xn--") ? (Punycode.decodeLabel(label) ?? label) : label
    }

    /// How many labels at the end are the public suffix: the listed
    /// two-label ones, and `com.sa`-style ones (a generic second level under
    /// a two-letter country code) we don't list.
    static func suffixCount(_ labels: [String]) -> Int {
        guard labels.count >= 3 else { return 1 }
        let last2 = labels.suffix(2)
        if multiLabelSuffixes.contains(last2.joined(separator: ".")) { return 2 }
        // Only where that country runs such a registry: `com.de` or `co.nl`
        // is somebody's domain, and `paypal.com.de` must still warn.
        if let tld = last2.last, secondLevelCountries.contains(tld), genericSecondLevels.contains(last2.first!) { return 2 }
        return 1
    }

    private static func match(host rawHost: String, proxied: Bool) -> Match? {
        var host = rawHost.lowercased()
        if host.hasSuffix(".") { host.removeLast() }
        // IPv6, single labels (localhost, intranet names), IPv4.
        guard !host.isEmpty, !host.contains(":"), host.contains(".") else { return nil }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard !labels.contains(where: \.isEmpty), !labels.allSatisfy({ Int($0) != nil }) else { return nil }
        // Proxies that spell the site they serve in one label
        // (`www-reddit-com.translate.goog`): judge the site they serve.
        if !proxied, let proxy = proxySuffixes.first(where: { host.hasSuffix("." + $0) }) {
            let before = String(host.dropLast(proxy.count + 1))
            // One label spelled with dashes, or (mcas.ms, older form) the host itself.
            // (Unicode hosts come as one punycode label: decode it first.)
            let served = before.contains(".") ? before : decode(before)
                .replacingOccurrences(of: "--", with: "\u{0}").replacingOccurrences(of: "-", with: ".")
                .replacingOccurrences(of: "\u{0}", with: "-")
            return match(host: served, proxied: true)
        }
        let reg = labels.count - suffixCount(labels) - 1
        guard reg >= 0 else { return nil }
        // The real site, or one of its subdomains: never.
        if realDomains.contains(where: { host == $0 || host.hasSuffix("." + $0) }) { return nil }

        let label = labels[reg]
        if let name = imitatedName(decode(label)) { return Match(name: name, site: sites[name]) }
        // A fake second level under a country without one: `apple.co.nl`,
        // `paypal.gov.de` (someone owns `co.nl`).
        if reg >= 1, genericSecondLevels.contains(label), let site = sites[labels[reg - 1]] {
            return Match(name: labels[reg - 1], site: site)
        }

        // Every hyphenated piece left of the suffix (`secure-paypa1.com`,
        // `paypa1.com.evil.xyz`, `xn--pple-43d.com.evil.xyz`).
        let tokens = labels[...reg].flatMap { decode($0).split(separator: "-").map(String.init) }
        for piece in tokens {
            if let name = imitatedName(piece) { return Match(name: name, site: sites[name]) }
        }

        // Target embedding: the site's own labels (or hyphenated pieces) in order.
        for (name, site) in sortedSites {
            let parts = site.split(separator: ".").map(String.init)
            // (The site itself and its subdomains returned above.)
            guard tokens.count >= parts.count else { continue }
            for i in 0...(tokens.count - parts.count) where Array(tokens[i..<(i + parts.count)]) == parts {
                return Match(name: name, site: site)
            }
        }
        return nil
    }

    /// The well-known name `label` (already decoded) passes for, if any.
    /// Never the name itself (`google.de` is not a lookalike of google).
    static func imitatedName(_ label: String) -> String? {
        guard !HostDisplay.wellKnownNames.contains(label) else { return nil }
        let skeleton = HostDisplay.skeleton(label)
        for candidate in [skeleton, fold(skeleton)] where HostDisplay.wellKnownNames.contains(candidate) {
            return candidate
        }
        return nil
    }

    /// Pairs of Latin letters that read as one in most fonts.
    static func fold(_ s: String) -> String {
        s.replacingOccurrences(of: "rn", with: "m").replacingOccurrences(of: "vv", with: "w")
    }

    // MARK: - What the warning says

    public static func title(_ m: Match) -> String {
        "This site’s name looks like \(m.site ?? m.name)"
    }

    public static func detail(_ m: Match, shownHost: String) -> String {
        "You’re on \(shownHost), which is not \(m.site ?? m.name). Sites with lookalike names are a common "
            + "phishing trick: don’t enter passwords or payment details here unless you’re sure."
    }

    // MARK: - Tables

    /// Where each well-known name lives (only the ones we are sure of).
    static let sites: [String: String] = [
        "google": "google.com", "gmail": "gmail.com", "youtube": "youtube.com", "facebook": "facebook.com",
        "instagram": "instagram.com", "whatsapp": "whatsapp.com", "twitter": "twitter.com", "apple": "apple.com",
        "icloud": "icloud.com", "microsoft": "microsoft.com", "live": "live.com", "outlook": "outlook.com",
        "office": "office.com", "amazon": "amazon.com", "paypal": "paypal.com", "netflix": "netflix.com",
        "linkedin": "linkedin.com", "github": "github.com", "gitlab": "gitlab.com", "wikipedia": "wikipedia.org",
        "yahoo": "yahoo.com", "bing": "bing.com", "ebay": "ebay.com", "dropbox": "dropbox.com", "adobe": "adobe.com",
        "spotify": "spotify.com", "steampowered": "steampowered.com", "steamcommunity": "steamcommunity.com",
        "discord": "discord.com", "telegram": "telegram.org", "tiktok": "tiktok.com", "reddit": "reddit.com",
        "zoom": "zoom.us", "slack": "slack.com", "notion": "notion.so", "openai": "openai.com",
        "chatgpt": "chatgpt.com", "claude": "claude.ai", "anthropic": "anthropic.com", "booking": "booking.com",
        "airbnb": "airbnb.com", "uber": "uber.com", "stripe": "stripe.com", "shopify": "shopify.com",
        "cloudflare": "cloudflare.com", "visa": "visa.com", "mastercard": "mastercard.com",
        "americanexpress": "americanexpress.com", "wise": "wise.com", "revolut": "revolut.com",
        "binance": "binance.com", "coinbase": "coinbase.com", "kraken": "kraken.com", "metamask": "metamask.io",
        "blockchain": "blockchain.com", "ledger": "ledger.com", "chase": "chase.com",
        "bankofamerica": "bankofamerica.com", "wellsfargo": "wellsfargo.com", "citibank": "citibank.com",
        "hsbc": "hsbc.com", "bbva": "bbva.com", "nubank": "nubank.com.br", "mercadolibre": "mercadolibre.com",
        "mercadopago": "mercadopago.com", "mercadolivre": "mercadolivre.com.br", "galicia": "bancogalicia.com",
        "bancogalicia": "bancogalicia.com", "brubank": "brubank.com", "afip": "afip.gob.ar", "arca": "arca.gob.ar",
        "anses": "anses.gob.ar", "rappi": "rappi.com", "pedidosya": "pedidosya.com", "despegar": "despegar.com",
        "bancolombia": "bancolombia.com",
    ]

    /// Addresses that are the real thing even where their label differs
    /// from the name (`bancogalicia.com` for galicia) or their own
    /// labels would look embedded.
    static let realDomains: Set<String> = Set(sites.values).union([
        // Real sites under a country code without second-level registries.
        "amazon.com.be",
    ])

    /// `sites`, in a fixed order for the embedding check.
    static let sortedSites = sites.sorted { $0.key < $1.key }

    /// Public suffixes of two labels, where the registrable name is the
    /// third label from the end (`paypa1.com.ar`), and hosting domains whose
    /// subdomains belong to anyone (`paypa1.github.io`). A short list, not
    /// the full Public Suffix List: what phishing in our users' countries uses.
    static let multiLabelSuffixes: Set<String> = [
        "co.uk", "org.uk", "ac.uk", "gov.uk", "com.ar", "gob.ar", "org.ar", "net.ar", "edu.ar", "com.br",
        "gov.br", "org.br", "net.br", "com.mx", "gob.mx", "org.mx", "com.co", "gov.co", "com.pe", "gob.pe",
        "com.uy", "com.py", "com.bo", "com.ec", "com.ve", "co.jp", "ne.jp", "or.jp", "com.au", "net.au",
        "org.au", "co.nz", "co.za", "com.cn", "com.tw", "com.hk", "co.kr", "co.in", "com.tr", "com.es", "co.il",
        "github.io", "gitlab.io", "vercel.app", "netlify.app", "pages.dev", "workers.dev", "web.app",
        "firebaseapp.com", "herokuapp.com", "blogspot.com", "azurewebsites.net", "glitch.me", "onrender.com",
        "ngrok.io", "ngrok-free.app", "replit.app", "wixsite.com", "weebly.com", "000webhostapp.com",
        "appspot.com", "r2.dev", "fly.dev", "duckdns.org", "us.com", "uk.com", "eu.org", "pp.ua", "github.dev",
        "surge.sh", "framer.app", "webflow.io", "carrd.co", "godaddysites.com", "square.site", "myshopify.com",
    ]

    /// Country codes whose registry sells names under `com.`, `co.`, `gov.`…
    /// (`google.com.sa`, `google.co.id`). Not `de`, `nl`, `fr`, `be`…, where
    /// `com.de` is an ordinary domain anyone can own.
    static let secondLevelCountries: Set<String> = [
        "af", "ag", "ai", "ao", "ar", "au", "bd", "bh", "bn", "bo", "br", "bw", "bz", "ck", "co", "cr", "cu", "cy",
        "do", "ec", "eg", "et", "fj", "gh", "gi", "gt", "hk", "id", "il", "in", "jm", "jp", "ke", "kh", "kr", "kw",
        "lb", "ls", "ly", "ma", "mm", "mt", "mx", "my", "mz", "na", "ng", "ni", "np", "nz", "om", "pa", "pe", "pg",
        "ph", "pk", "pr", "py", "qa", "sa", "sb", "sg", "sl", "sv", "th", "tj", "tr", "tw", "tz", "ua", "ug", "uk",
        "uy", "uz", "vc", "ve", "vi", "vn", "za", "zm", "zw",
    ]

    /// Second-level labels that are a public suffix under those country
    /// codes (`com.sa`, `co.id`, `gob.ec`), listed or not.
    static let genericSecondLevels: Set<String> = [
        "com", "co", "net", "org", "gov", "gob", "edu", "ac", "or", "ne", "go", "mil", "nom", "biz", "info",
    ]

    /// Proxies whose first label is the served site's host with `.` as `-`
    /// and `-` as `--`: Google Translate, the AMP cache, Microsoft Defender
    /// for Cloud Apps.
    static let proxySuffixes: [String] = ["translate.goog", "cdn.ampproject.org", "mcas.ms"]
}
