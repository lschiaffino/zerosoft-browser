import Foundation

/// Converts the element-hiding filters of an Adblock Plus–syntax list
/// (EasyList's `##`) into WebKit `css-display-none` rules, for their own
/// compiled list (its `ignore-previous-rules` must not reach the network
/// rules).
///
/// What WebKit can't express the same way is skipped, never widened:
/// - extended and procedural filters (`#?#`, `#$#`, scriptlets `##+js(…)`,
///   `:-abp-…`, `:has-text(…)`, `:xpath(…)`, `:style(…)`, `:upward(…)`,
///   `:remove(…)`, `:matches-css…`, HTML filters `##^`);
/// - domain lists mixing included and excluded sites, wildcard TLDs
///   (`google.*`), non-ASCII text.
///
/// Exceptions:
/// - `site#@#sel` takes `site` out of that selector's rules (an
///   `unless-domain` on the generic rule, the site removed from a specific
///   one's `if-domain`); one without sites, or one that can't be said
///   (`google.*#@#sel`, `~site#@#sel`), drops the selector everywhere;
/// - `@@pattern$generichide` stops every generic rule on the pages whose
///   address matches (EasyList's own `@@://127.0.0.1$generichide`);
/// - `@@pattern$elemhide` (or `$document`) stops all of them there.
/// A page-wide exception that can't be converted is skipped and counted:
/// the one case where a skip hides more than the list means.
///
/// The two parts compile apart (`Part`): generic selectors go into every
/// page's style sheets (about 13,600 in EasyList, a few MB in each page's
/// process), site-specific ones only into their sites' pages.
///
/// Hiding applies to the page, not to the frames in it (see `hide`).
///
/// One rule per selector: WebKit checks each selector on its own and drops
/// only the one it can't parse (it merges same-trigger rules into one
/// stylesheet itself). `isSafeSelector` keeps out what it might misread.
public enum CosmeticFilters {
    /// Bump when the conversion changes, so a cached compiled list is rebuilt.
    public static let converterVersion = 3

    /// Which filters to convert: the generic ones (`##sel`, `~site##sel`)
    /// with their `$generichide` exceptions, the site-specific ones
    /// (`site##sel`), or both. `$elemhide` exceptions end every part.
    public enum Part: String { case all, generic, siteSpecific }

    public struct Result {
        public var rules: [[String: Any]]
        /// Hiding filters that couldn't be converted.
        public var skipped: Int

        public func json() -> String? {
            guard let data = try? JSONSerialization.data(withJSONObject: rules, options: [.sortedKeys]) else { return nil }
            return String(decoding: data, as: UTF8.self)
        }
    }

    /// Pseudo-classes and syntax only ad blockers' own engines understand.
    static let procedural = [":-abp-", ":has-text(", ":xpath(", ":style(", ":upward(", ":remove(", ":matches-",
                             ":min-text-length(", ":watch-attr(", ":contains(", ":nth-ancestor(", ":if(", ":if-not(",
                             ":matches-path(", ":others(", ":remove-attr(", ":remove-class("]

    public static func convert(_ text: String, part: Part = .all) -> Result {
        // selector → sites where it hides (empty: everywhere)
        var generic: [String] = []
        var genericSeen = Set<String>()
        var specific: [String: [String]] = [:]    // selector → sites
        var specificOrder: [String] = []
        var genericExcept: [String: [String]] = [:]  // selector → sites excepted
        var specificExcept: [String: Set<String>] = [:]
        var droppedEverywhere = Set<String>()
        var genericHide: [[String: Any]] = []   // ignore-previous-rules triggers
        var elemHide: [[String: Any]] = []
        var skipped = 0

        text.enumerateLines { raw, _ in
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("!") || line.hasPrefix("[") { return }
            if line.hasPrefix("@@") {
                // Page-wide exceptions from the network part of the list.
                guard let page = pageException(line) else { return }
                guard let triggers = page.triggers else { skipped += 1; return }
                if page.all { elemHide += triggers } else { genericHide += triggers }
                return
            }
            guard let parsed = parse(line) else {
                if FilterList.isCosmetic(line) { skipped += 1 }
                return
            }
            let sel = parsed.selector
            guard line.allSatisfy(\.isASCII), isSafeSelector(sel), let domains = sites(parsed.domains) else {
                // An exception that can't be said (`google.*#@#sel`) drops
                // its selector everywhere: hiding less, never more.
                if parsed.isException { droppedEverywhere.insert(sel) }
                skipped += 1; return
            }
            if parsed.isException {
                if domains.include.isEmpty && domains.exclude.isEmpty { droppedEverywhere.insert(sel); return }
                // `~site#@#` (an exception everywhere but a site) has no
                // faithful form: the selector goes everywhere.
                guard domains.exclude.isEmpty else { droppedEverywhere.insert(sel); skipped += 1; return }
                genericExcept[sel, default: []].append(contentsOf: domains.include)
                specificExcept[sel, default: []].formUnion(domains.include)
                return
            }
            if domains.include.isEmpty && domains.exclude.isEmpty {
                if genericSeen.insert(sel).inserted { generic.append(sel) }
            } else if domains.include.isEmpty {
                // `~a.com##sel`: everywhere but those sites.
                if genericSeen.insert(sel).inserted { generic.append(sel) }
                genericExcept[sel, default: []].append(contentsOf: domains.exclude)
            } else if domains.exclude.isEmpty {
                if specific[sel] == nil { specificOrder.append(sel) }
                specific[sel, default: []].append(contentsOf: domains.include)
            } else {
                skipped += 1
            }
        }

        var rules: [[String: Any]] = []
        // Top frame only: WebKit judges if-domain/unless-domain by the top
        // page, and a `$generichide` exception by each frame's own address,
        // where Adblock Plus means the document and the page it's in. In a
        // frame they would hide more than the list says; there they hide
        // nothing.
        // The page's own load only: WebKit checks a css-display-none rule
        // on every load in the page, and a page exception (`$generichide`,
        // `$elemhide`) matches by address, so any load from another address
        // (a CDN, an image) brought back the hiding the list turned off.
        func hide(_ selector: String, _ condition: (key: String, sites: [String])?) {
            var trigger: [String: Any] = ["url-filter": ".*", "load-context": ["top-frame"], "resource-type": ["document"]]
            if let condition { trigger[condition.key] = condition.sites }
            rules.append(["trigger": trigger, "action": ["type": "css-display-none", "selector": selector]])
        }
        func ignore(_ triggers: [[String: Any]]) {
            for trigger in triggers { rules.append(["trigger": trigger, "action": ["type": "ignore-previous-rules"]]) }
        }

        // Generic: everywhere, or everywhere but the sites excepted from it.
        for sel in generic where part != .siteSpecific && !droppedEverywhere.contains(sel) {
            if let excepted = genericExcept[sel] { hide(sel, ("unless-domain", unique(excepted))) } else { hide(sel, nil) }
        }
        if part != .siteSpecific { ignore(genericHide) }
        // Specific: per selector, minus the sites excepted from it.
        for sel in specificOrder where part != .generic && !droppedEverywhere.contains(sel) {
            let excepted = specificExcept[sel] ?? []
            // `a.com#@#sel` takes out a.com and its subdomains.
            let sites = unique(specific[sel]!).filter { site in !excepted.contains { covers($0, site) } }
            // `sub.a.com#@#sel` under `a.com##sel` can't be said with
            // if-domain (it would still hide on sub.a.com): not hidden.
            if sites.isEmpty || sites.contains(where: { site in excepted.contains { covers(site, $0) } }) { continue }
            hide(sel, ("if-domain", sites))
        }
        ignore(elemHide)
        return Result(rules: rules, skipped: skipped)
    }

    /// `@@pattern$generichide` (generic rules off on the pages it matches),
    /// `$elemhide` or `$document` (all hiding off): nil for any other line;
    /// `triggers` nil when it can't be converted. The pattern is matched
    /// against the page's address, as the network converter does
    /// (`@@://127.0.0.1$generichide`, `@@||site^$elemhide`); `$domain=`
    /// alone (`@@$generichide,domain=a.com|b.com`) goes by the page's site.
    static func pageException(_ line: String) -> (all: Bool, triggers: [[String: Any]]?)? {
        guard let dollar = line.lastIndex(of: "$") else { return nil }
        let options = line[line.index(after: dollar)...].lowercased().split(separator: ",").map(String.init)
        let generic: Set<String> = ["generichide", "ghide"], all: Set<String> = ["elemhide", "ehide", "document"]
        let wantsAll = options.contains(where: all.contains)
        guard wantsAll || options.contains(where: generic.contains) else { return nil }
        let pattern = line[line.index(line.startIndex, offsetBy: 2)..<dollar]
        var condition: (key: String, value: [String])?
        for option in options where !generic.contains(option) && !all.contains(option) {
            // Anything else (`$document,subdocument`, `~third-party`) narrows
            // it in ways that aren't said here: skipped.
            guard option.hasPrefix("domain="), condition == nil,
                  let c = FilterList.domainCondition(String(option.dropFirst("domain=".count))) else { return (wantsAll, nil) }
            condition = c
        }
        guard line.allSatisfy(\.isASCII) else { return (wantsAll, nil) }
        let filters: [String]
        if pattern.isEmpty || pattern == "*" {
            // Every page, so it needs the site list.
            guard condition != nil else { return (wantsAll, nil) }
            filters = [".*"]
        } else {
            filters = FilterList.urlFilters(pattern)
            if filters.isEmpty { return (wantsAll, nil) }
        }
        return (wantsAll, filters.map { filter in
            var trigger: [String: Any] = ["url-filter": filter]
            if let condition { trigger[condition.key] = condition.value }
            return trigger
        })
    }

    /// `a.com,~b.com##sel` → its parts; nil for anything that isn't plain
    /// element hiding (`#?#`, `#$#`, scriptlets, HTML filters).
    static func parse(_ line: String) -> (domains: Substring, selector: String, isException: Bool)? {
        let isException: Bool
        let range: Range<String.Index>
        if let r = line.range(of: "#@#") { isException = true; range = r }
        else if let r = line.range(of: "##") { isException = false; range = r }
        else { return nil }
        let domains = line[..<range.lowerBound]
        // `#@?#`, `#$#`… end in another marker; `##+js(` and `##^` aren't CSS.
        if domains.hasSuffix("#") || domains.contains("#") { return nil }
        let selector = line[range.upperBound...].trimmingCharacters(in: .whitespaces)
        if selector.isEmpty || selector.hasPrefix("+js(") || selector.hasPrefix("^") { return nil }
        return (domains, selector, isException)
    }

    /// Sites of a hiding filter as WebKit `*site` entries; nil when one of
    /// them isn't a plain domain (`google.*`, an IP with a port, …).
    static func sites(_ list: Substring) -> (include: [String], exclude: [String])? {
        var include: [String] = [], exclude: [String] = []
        for part in list.split(separator: ",") {
            let negated = part.hasPrefix("~")
            let domain = (negated ? part.dropFirst() : part).lowercased()
            guard FilterList.isDomain(domain) else { return nil }
            if negated { exclude.append("*" + domain) } else { include.append("*" + domain) }
        }
        return (include, exclude)
    }

    /// A selector WebKit's CSS parser takes as it is: no procedural
    /// pseudo-classes, balanced brackets and quotes, nothing that would end
    /// the rule early. Conservative: a skipped selector only hides less.
    static func isSafeSelector(_ s: String) -> Bool {
        guard !s.isEmpty, s.count <= 1_000, s.allSatisfy(\.isASCII) else { return false }
        let lower = s.lowercased()
        if procedural.contains(where: lower.contains) { return false }
        if s.contains("{") || s.contains("}") || s.contains(";") || s.contains("/*") || s.contains("\\") { return false }
        // A comma at the top level would make one filter several, and a
        // bad part drops the shared chunk: one selector per filter only.
        var paren = 0, bracket = 0
        var quote: Character? = nil
        for c in s {
            if let q = quote { if c == q { quote = nil }; continue }
            switch c {
            case "\"", "'": quote = c
            case "(": paren += 1
            case ")": paren -= 1; if paren < 0 { return false }
            case "[": bracket += 1
            case "]": bracket -= 1; if bracket < 0 { return false }
            case "," where paren == 0 && bracket == 0: return false
            default: break
            }
        }
        return quote == nil && paren == 0 && bracket == 0
    }

    /// Whether the `*site` entry `parent` names `site` or a parent domain of it.
    static func covers(_ parent: String, _ site: String) -> Bool {
        let p = parent.drop { $0 == "*" }, s = site.drop { $0 == "*" }
        return s == p || s.hasSuffix("." + p)
    }

    static func unique(_ sites: [String]) -> [String] {
        var seen = Set<String>()
        return sites.filter { seen.insert($0).inserted }
    }
}
