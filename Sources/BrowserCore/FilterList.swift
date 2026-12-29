import CryptoKit
import Foundation

/// Converts an Adblock Plus–syntax filter list (EasyPrivacy, EasyList) into
/// WebKit content rules (`WKContentRuleList` JSON).
///
/// Only network filters are converted; anything WebKit can't express the same
/// way is skipped, never widened (a skipped rule blocks less, it never blocks
/// more than the list meant):
/// - element hiding (`##`, `#@#`, `#?#`, …) and scriptlets;
/// - regular-expression filters (`/…/`): WebKit's regex has no alternation
///   or counted repeats;
/// - options WebKit has no equivalent for (`redirect`, `csp`, `removeparam`,
///   `rewrite`, `header`, `method`, `badfilter`, `popup`, …);
/// - `$domain=` mixing included and excluded sites, or with a wildcard TLD;
/// - anything with non-ASCII characters.
///
/// Like Adblock Plus, a block rule never stops the page itself (a top-level
/// navigation, such as a click through a tracking link): rules without types
/// apply to subresources, and `subdocument` only to frames. Exceptions (`@@`)
/// become `ignore-previous-rules` and are emitted after every block rule, so
/// they win as they do in the list. Like Adblock Plus, exceptions reach
/// across lists: `convert(_:sharingExceptionsOf:)` appends the other lists'
/// (EasyPrivacy and EasyList fix each other's over-blocking that way, and
/// each is its own compiled list). An exception with `$domain=` also gets a
/// frame form (`if-frame-url`): Adblock Plus judges `domain=` by the
/// document that makes the request, and some exceptions name a frame that
/// is never the top page (`domain=imasdk.googleapis.com`, a video player).
public enum FilterList {
    /// Bump when the conversion changes, so a cached compiled list is rebuilt.
    public static let converterVersion = 5

    /// WebKit refuses a list with more rules than this.
    public static let maxRules = 150_000

    public struct Result {
        public var rules: [[String: Any]]
        /// Network filters that couldn't be converted (cosmetic ones aren't counted).
        public var skipped: Int
        /// The `! Version:` line of the list's header, if any.
        public var version: String?

        /// The rules as WebKit's JSON.
        public func json() -> String? {
            guard let data = try? JSONSerialization.data(withJSONObject: rules, options: [.sortedKeys]) else { return nil }
            return String(decoding: data, as: UTF8.self)
        }
    }

    /// Subresource types a rule without type options applies to (everything
    /// but `document`: the page itself and frames).
    static let subresourceTypes = ["font", "image", "media", "raw", "script", "style-sheet", "svg-document"]

    /// ABP type option → WebKit resource types. `subdocument` is handled
    /// apart (it needs `load-context`).
    static let typeMap: [String: [String]] = [
        "script": ["script"], "image": ["image"], "stylesheet": ["style-sheet"], "font": ["font"],
        "media": ["media"], "xmlhttprequest": ["raw"],
    ]

    /// Types WebKit only has inside `raw` (with fetch and XHR) on macOS 14:
    /// a rule for them alone would also block the page's fetches (Blazor's
    /// `/_blazor/*$ping`), so it's skipped. Next to `xmlhttprequest` they
    /// are covered by its `raw`.
    static let rawOnlyTypes: Set<String> = ["ping", "websocket", "other"]

    /// Options that don't change what a rule matches here.
    static let ignoredOptions: Set<String> = ["important"]

    /// The store identifier of a compiled list, without its rule count:
    /// `zerosoft-filter-easyprivacy-v3-<digest>`. A list with other content
    /// (pass a digest of the file) or a new converter gets a new
    /// identifier, so it is rebuilt.
    public static func storeBase(prefix: String, name: String, version: String) -> String {
        let safe = String(version.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) && $0.isASCII }.map(Character.init))
        return "\(prefix)\(name)-v\(converterVersion)-\(safe.isEmpty ? "unknown" : safe)"
    }

    /// First 12 hex digits of the SHA-256 of a list file: its identity in
    /// the store (a list without a version line, or edited in place, still
    /// gets rebuilt).
    public static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    public static func digest(_ text: String) -> String { digest(Data(text.utf8)) }

    /// The digest of several files together (a list and the lists whose
    /// exceptions it takes), hashed one after the other without copying
    /// them into one buffer.
    public static func digest(_ parts: [Data]) -> String {
        var hasher = SHA256()
        for (i, part) in parts.enumerated() {
            if i > 0 { hasher.update(data: Data([0])) }
            hasher.update(data: part)
        }
        return hasher.finalize().prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    /// `base` plus the rule count: what the list is compiled under.
    public static func storeIdentifier(base: String, ruleCount: Int) -> String { "\(base)-\(ruleCount)" }

    /// The rule count of a compiled list's identifier when it was compiled
    /// from `base`; nil for any other identifier.
    public static func ruleCount(_ identifier: String, base: String) -> Int? {
        guard identifier.hasPrefix(base + "-") else { return nil }
        let rest = identifier.dropFirst(base.count + 1)
        guard !rest.isEmpty, rest.allSatisfy(\.isASCII), rest.allSatisfy(\.isNumber) else { return nil }
        return Int(rest)
    }

    public static func convert(_ text: String) -> Result {
        var blocks: [[String: Any]] = []
        var exceptions: [[String: Any]] = []
        var skipped = 0
        var version: String?
        text.enumerateLines { raw, _ in
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("[") { return }
            if line.hasPrefix("!") {
                if version == nil, line.hasPrefix("! Version:") {
                    version = line.dropFirst("! Version:".count).trimmingCharacters(in: .whitespaces)
                }
                return
            }
            if isCosmetic(line) { return }
            if let converted = convertLine(line) {
                if converted.isException { exceptions.append(contentsOf: converted.rules) } else { blocks.append(contentsOf: converted.rules) }
            } else {
                skipped += 1
            }
        }
        return Result(rules: blocks + exceptions, skipped: skipped, version: version)
    }

    /// `text` converted, with the exceptions of the `shared` lists after its
    /// own: exceptions only ever let more through.
    public static func convert(_ text: String, sharingExceptionsOf shared: [String]) -> Result {
        var result = convert(text)
        for other in shared { result.rules += exceptions(other) }
        return result
    }

    /// The converted `@@` filters of a list.
    static func exceptions(_ text: String) -> [[String: Any]] {
        var rules: [[String: Any]] = []
        text.enumerateLines { raw, _ in
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("@@"), !isCosmetic(line), let converted = convertLine(line), converted.isException else { return }
            rules += converted.rules
        }
        return rules
    }

    /// `*example.com` (an if-domain entry) as an if-frame-url regex: a frame
    /// on that site or a subdomain. The host must end the authority (only a
    /// port may follow): `https://site.com:x@evil.com/` is a frame on
    /// evil.com, with site.com as its user name.
    static func frameURL(_ domain: String) -> String {
        let host = domain.hasPrefix("*") ? String(domain.dropFirst()) : domain
        return "^[^:]+://+([^/:@]+\\.)?" + host.replacingOccurrences(of: ".", with: "\\.") + "(:[0-9]+)?/"
    }

    static func isCosmetic(_ line: String) -> Bool {
        ["##", "#@#", "#?#", "#$#", "#%#", "#@?#", "#@$#", "#@%#"].contains { line.contains($0) }
    }

    /// One filter line → its WebKit rules (one, or two when it also names
    /// frames), or nil when it can't be converted faithfully.
    static func convertLine(_ line: String) -> (rules: [[String: Any]], isException: Bool)? {
        guard line.allSatisfy({ $0.isASCII }) else { return nil }
        var body = Substring(line)
        let isException = body.hasPrefix("@@")
        if isException { body = body.dropFirst(2) }

        var optionText: Substring = ""
        if let dollar = body.lastIndex(of: "$"), !(body.hasPrefix("/") && body.hasSuffix("/")) {
            optionText = body[body.index(after: dollar)...]
            body = body[..<dollar]
        }
        // Regular-expression filters.
        if body.count > 1, body.hasPrefix("/"), body.hasSuffix("/") { return nil }
        guard !body.isEmpty else { return nil }

        var trigger: [String: Any] = [:]
        var types: Set<String>? = nil      // nil: no type option given
        var negatedTypes: Set<String> = []
        var frames = false                  // subdocument
        var noFrames = false                // ~subdocument
        var wholeSite = false               // @@…$document
        var rawOnly = false                 // ping, websocket, other
        var others = false                  // any option but document
        for option in optionText.split(separator: ",").map({ $0.lowercased() }) where !option.isEmpty {
            let negated = option.hasPrefix("~")
            let name = negated ? String(option.dropFirst()) : option
            if name != "document" { others = true }
            switch name {
            case "third-party", "3p":
                trigger["load-type"] = [negated ? "first-party" : "third-party"]
            case "first-party", "1p":
                trigger["load-type"] = [negated ? "third-party" : "first-party"]
            case "match-case":
                if !negated { trigger["url-filter-is-case-sensitive"] = true }
            case "document" where isException && !negated:
                wholeSite = true
            case "subdocument":
                if negated { noFrames = true } else { frames = true }
            case _ where name.hasPrefix("domain="):
                guard let domains = domainCondition(String(name.dropFirst("domain=".count))) else { return nil }
                trigger[domains.key] = domains.value
            case _ where ignoredOptions.contains(name):
                continue
            case _ where rawOnlyTypes.contains(name):
                if isException {
                    // A wider exception only blocks less: raw for ping
                    // (`@@||liveapi.cleverpush.com/websocket$websocket`),
                    // and ~ping lets everything through.
                    if !negated { types = (types ?? []).union(["raw"]) }
                    continue
                }
                // ~ping can't be taken out of raw.
                if negated { return nil }
                rawOnly = true
            default:
                guard let mapped = typeMap[name] else { return nil }
                if negated { negatedTypes.formUnion(mapped) } else { types = (types ?? []).union(mapped) }
            }
        }

        // Only ping/websocket/other: no WebKit type for them alone.
        if rawOnly && types == nil && !frames { return nil }

        if wholeSite {
            // `@@||example.com^$document`: nothing is blocked on that site's
            // pages. Only the plain host form, without other options, maps
            // onto WebKit's if-domain.
            guard let host = plainHost(body), !others else { return nil }
            trigger = ["url-filter": ".*", "if-domain": ["*" + host]]
            return ([["trigger": trigger, "action": ["type": "ignore-previous-rules"]]], true)
        }

        let filters = urlFilters(body)
        guard !filters.isEmpty else { return nil }
        let action: [String: Any] = ["type": isException ? "ignore-previous-rules" : "block"]

        var rules: [[String: Any]] = []
        for filter in filters {
        trigger["url-filter"] = filter
        // Subresource rule.
        var sub: Set<String>
        if let types { sub = types } else if frames { sub = [] } else { sub = Set(subresourceTypes) }
        sub.subtract(negatedTypes)
        if !sub.isEmpty {
            var t = trigger
            t["resource-type"] = sub.sorted()
            rules.append(["trigger": t, "action": action])
        }
        // Frame rule: asked for, or implied by no types at all (an
        // exception without types must also let frames load).
        if frames || (types == nil && isException && !noFrames && negatedTypes.isEmpty) {
            var t = trigger
            t["resource-type"] = ["document"]
            t["load-context"] = ["child-frame"]
            rules.append(["trigger": t, "action": action])
        }
        }
        // An exception for some sites also applies in frames on them.
        if isException, let domains = trigger["if-domain"] as? [String] {
            rules += rules.map { rule in
                var r = rule
                var t = rule["trigger"] as? [String: Any] ?? [:]
                t["if-domain"] = nil
                t["if-frame-url"] = domains.map(frameURL)
                r["trigger"] = t
                return r
            }
        }
        // Only negated types that cancel everything (`$~script,~image,…`).
        return rules.isEmpty ? nil : (rules, isException)
    }

    /// `a.com|b.com` → if-domain, `~a.com|~b.com` → unless-domain; nil when
    /// mixed, empty, or with a wildcard TLD (`google.*`).
    static func domainCondition(_ value: String) -> (key: String, value: [String])? {
        var include: [String] = [], exclude: [String] = []
        for part in value.split(separator: "|") {
            let negated = part.hasPrefix("~")
            let domain = (negated ? part.dropFirst() : part).lowercased()
            guard isDomain(domain) else { return nil }
            if negated { exclude.append("*" + domain) } else { include.append("*" + domain) }
        }
        if !include.isEmpty && exclude.isEmpty { return ("if-domain", include) }
        if include.isEmpty && !exclude.isEmpty { return ("unless-domain", exclude) }
        return nil
    }

    static func isDomain(_ s: String) -> Bool {
        !s.isEmpty && !s.hasPrefix(".") && !s.hasSuffix(".") && s.contains(".")
            && s.allSatisfy { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" }
    }

    /// `||example.com^` (or `||example.com`) → "example.com".
    static func plainHost(_ pattern: Substring) -> String? {
        guard pattern.hasPrefix("||") else { return nil }
        var host = pattern.dropFirst(2)
        if host.hasSuffix("^") { host = host.dropLast() }
        let s = host.lowercased()
        return isDomain(s) ? s : nil
    }

    /// The ABP pattern as WebKit url-filter regexes: one, or two when it
    /// ends in a separator (`/pixel.gif^` also matches at the end of the
    /// address, which a regex without alternation can't say in one). Empty
    /// when it can't be converted.
    static func urlFilters(_ pattern: Substring) -> [String] {
        guard let filter = urlFilter(pattern) else { return [] }
        let sep = "[^a-zA-Z0-9_.%-]"
        // After a host the address always goes on (with / or :).
        if filter.hasSuffix(sep), plainHost(pattern) == nil {
            return [filter, String(filter.dropLast(sep.count)) + "$"]
        }
        return [filter]
    }

    /// The ABP pattern as a WebKit url-filter regex, or nil when it can't be.
    static func urlFilter(_ pattern: Substring) -> String? {
        var p = pattern
        var out = ""
        if p.hasPrefix("||") {
            // Any scheme, the host or any subdomain of it.
            out = "^[^:]+://+([^/]+\\.)?"
            p = p.dropFirst(2)
        } else if p.hasPrefix("|") {
            p = p.dropFirst()
            // `|*foo` anchors nothing.
            if !p.hasPrefix("*") { out = "^" }
        }
        var endAnchor = false
        if p.hasSuffix("|") { endAnchor = true; p = p.dropLast() }
        while p.hasPrefix("*") { p = p.dropFirst() }
        if !endAnchor { while p.hasSuffix("*") { p = p.dropLast() } }
        // A filter that would match every URL ("*", "|", "") is a mistake
        // in the list or needs options we dropped: never block everything.
        let literal = String(p.filter { $0 != "*" && $0 != "^" }).lowercased()
        guard !literal.isEmpty else { return nil }
        // Without a host anchor, a pattern too short to mean anything, or
        // one every web address contains ("/", "http", "://"), would block
        // everything.
        if !out.hasPrefix("^[^:]") && (literal.count < 3 || ["https://www.", "http://www.", "wss://", "/"].contains { $0.contains(literal) }) { return nil }
        for c in p {
            switch c {
            case "*": out += ".*"
            // ABP's separator: anything but a letter, digit or _ - . %.
            // (Its "or the end of the address" has no WebKit form; the URL
            // after a host always goes on with / or :.)
            case "^": out += "[^a-zA-Z0-9_.%-]"
            case ".", "+", "?", "(", ")", "[", "]", "{", "}", "\\", "$", "|":
                // WebKit's regex has no | or {}; escaped they're literals.
                out += "\\" + String(c)
            default: out.append(c)
            }
        }
        if endAnchor { out += "$" }
        return out
    }
}
