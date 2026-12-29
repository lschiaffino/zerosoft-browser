import Foundation

/// What `--tracker-bench` measures on real sites: requests a page made to
/// other sites (third-party), and loads the blocker stopped. Run once per
/// blocking level to compare: `none` stands in for a browser without
/// built-in blocking (Chrome), `starter` is the hand-written list, `all`
/// adds the filter lists.
public enum TrackerReport {
    /// Second-level labels under which registrations sit one level deeper
    /// (`bbc.co.uk`, `globo.com.br`). A small, fixed approximation of the
    /// public suffix list, enough to group a page's own hosts.
    static let secondLevel: Set<String> = ["co", "com", "net", "org", "gov", "ac", "edu", "ne", "or", "go", "gob", "nic"]

    /// The site a host belongs to: `www.news.bbc.co.uk` → `bbc.co.uk`,
    /// `static.cnn.io` → `cnn.io`. IP addresses and single labels are their
    /// own site.
    public static func site(ofHost host: String) -> String {
        let h = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        if h.contains(":") || h.allSatisfy({ $0.isNumber || $0 == "." }) { return h }
        let labels = h.split(separator: ".")
        guard labels.count > 2 else { return h }
        let tld = labels[labels.count - 1], second = labels[labels.count - 2]
        let take = (tld.count == 2 && secondLevel.contains(String(second))) ? 3 : 2
        return labels.suffix(take).joined(separator: ".")
    }

    /// One page's numbers.
    public struct Page: Equatable, Sendable {
        public var url: String
        /// Requests the page made that reached the network (resource timing).
        public var requests: Int
        /// Those to another site than the page's.
        public var thirdParty: Int
        /// Distinct other sites contacted.
        public var thirdPartySites: Int
        /// Loads the content rules stopped (WebKit's count).
        public var blocked: Int
        public var loaded: Bool

        public init(url: String, requests: Int, thirdParty: Int, thirdPartySites: Int, blocked: Int, loaded: Bool) {
            self.url = url; self.requests = requests; self.thirdParty = thirdParty
            self.thirdPartySites = thirdPartySites; self.blocked = blocked; self.loaded = loaded
        }
    }

    /// The page's numbers from the URLs of the requests it made.
    public static func page(url: URL, requestURLs: [String], blocked: Int) -> Page {
        let own = url.host.map(site(ofHost:)) ?? ""
        var third = 0
        var sites: Set<String> = []
        var requests = 0
        for s in requestURLs {
            guard let u = URL(string: s), let scheme = u.scheme?.lowercased(), scheme == "http" || scheme == "https",
                  let host = u.host else { continue }
            requests += 1
            let other = site(ofHost: host)
            if other != own { third += 1; sites.insert(other) }
        }
        return Page(url: url.absoluteString, requests: requests, thirdParty: third, thirdPartySites: sites.count, blocked: blocked, loaded: true)
    }

    public struct Totals: Equatable, Sendable {
        public var pages = 0
        public var requests = 0
        public var thirdParty = 0
        public var thirdPartySites = 0
        public var blocked = 0
    }

    /// Sums over the pages that loaded.
    public static func totals(_ pages: [Page]) -> Totals {
        var t = Totals()
        for p in pages where p.loaded {
            t.pages += 1; t.requests += p.requests; t.thirdParty += p.thirdParty
            t.thirdPartySites += p.thirdPartySites; t.blocked += p.blocked
        }
        return t
    }

    /// Change from `base` to `value` in percent, rounded; nil without a base.
    public static func change(from base: Int, to value: Int) -> Int? {
        guard base > 0 else { return nil }
        return Int((Double(value - base) / Double(base) * 100).rounded())
    }

    /// Sites to load: one per line, `#` comments and blank lines skipped,
    /// http(s) only.
    public static func sites(fromList text: String) -> [URL] {
        text.split(whereSeparator: \.isNewline).compactMap { raw in
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#"), let u = URL(string: line),
                  let scheme = u.scheme?.lowercased(), scheme == "http" || scheme == "https", u.host != nil else { return nil }
            return u
        }
    }
}
