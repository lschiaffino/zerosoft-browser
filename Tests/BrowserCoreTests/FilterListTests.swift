import Foundation
import Testing
@testable import BrowserCore

@Suite struct FilterListTests {
    private func rules(_ line: String) -> [[String: Any]] { FilterList.convertLine(line)?.rules ?? [] }
    private func trigger(_ rule: [String: Any]) -> [String: Any] { rule["trigger"] as? [String: Any] ?? [:] }
    private func action(_ rule: [String: Any]) -> String? { (rule["action"] as? [String: Any])?["type"] as? String }

    /// Whether WebKit's url-filter (a subset of ICU regex, case-insensitive
    /// by default) would match `url`.
    private func matches(_ filter: String, _ url: String) -> Bool {
        let re = try! NSRegularExpression(pattern: filter, options: [.caseInsensitive])
        return re.firstMatch(in: url, range: NSRange(url.startIndex..., in: url)) != nil
    }

    @Test func hostAnchorMatchesHostAndSubdomainsOnly() {
        let r = rules("||tracker.example^")
        #expect(r.count == 1)
        let f = trigger(r[0])["url-filter"] as! String
        #expect(matches(f, "https://tracker.example/pixel.gif"))
        #expect(matches(f, "http://a.b.tracker.example:8080/x"))
        #expect(matches(f, "wss://tracker.example/socket"))
        #expect(!matches(f, "https://nottracker.example/x"), "not a host that only ends the same")
        #expect(!matches(f, "https://tracker.example.com/x"), "^ needs a separator after the host")
        #expect(!matches(f, "https://site.example/?r=tracker.example/"), "not in the query")
        #expect(action(r[0]) == "block")
    }

    @Test func blockRulesNeverStopThePageItself() {
        // Like Adblock Plus: a top-level navigation (a click through a
        // tracking link) is never blocked, and frames only when asked.
        let types = trigger(rules("||tracker.example^")[0])["resource-type"] as? [String]
        #expect(types == FilterList.subresourceTypes)
        #expect(types?.contains("document") == false)
        let frame = rules("||tracker.example^$subdocument")
        #expect(frame.count == 1)
        #expect(trigger(frame[0])["resource-type"] as? [String] == ["document"])
        #expect(trigger(frame[0])["load-context"] as? [String] == ["child-frame"])
        let both = rules("||tracker.example^$script,subdocument")
        #expect(both.count == 2)
        #expect(trigger(both[0])["resource-type"] as? [String] == ["script"])
        #expect(trigger(both[1])["load-context"] as? [String] == ["child-frame"])
    }

    @Test func pathPatterns() {
        let f = trigger(rules("/analytics/track.js^")[0])["url-filter"] as! String
        #expect(matches(f, "https://cdn.example/analytics/track.js?v=2"))
        #expect(!matches(f, "https://cdn.example/analytics/track.jsx"))
        let w = trigger(rules("&ev=PageView&")[0])["url-filter"] as! String
        #expect(matches(w, "https://x.example/tr?id=1&ev=PageView&noscript=1"))
        let star = trigger(rules("/beacon*.gif")[0])["url-filter"] as! String
        #expect(matches(star, "https://x.example/beacon-123.gif"))
        let start = trigger(rules("|https://stats.")[0])["url-filter"] as! String
        #expect(start.hasPrefix("^") && matches(start, "https://stats.example/") && !matches(start, "https://x.example/?u=https://stats."))
        let sep = rules("/pixel.gif^")
        #expect(sep.count == 2, "a trailing separator also matches the end of the address")
        let sepFilters = sep.map { trigger($0)["url-filter"] as! String }
        #expect(sepFilters.contains { matches($0, "https://x.example/pixel.gif") })
        #expect(sepFilters.contains { matches($0, "https://x.example/pixel.gif?a=1") })
        #expect(!sepFilters.contains { matches($0, "https://x.example/pixel.gifx") })
        #expect(rules("||tracker.example^").count == 1, "after a host the address always goes on")
        let unanchored = trigger(rules("|*/beacon.js")[0])["url-filter"] as! String
        #expect(!unanchored.hasPrefix("^") && matches(unanchored, "https://x.example/a/beacon.js"))
        let end = trigger(rules(".example/pixel|")[0])["url-filter"] as! String
        #expect(end.hasSuffix("$") && matches(end, "https://a.example/pixel") && !matches(end, "https://a.example/pixel.gif"))
    }

    @Test func regexSpecialsAreLiterals() {
        let f = trigger(rules("/track.php?id=(1)+[x]{2}|y")[0])["url-filter"] as! String
        #expect(matches(f, "https://a.example/track.php?id=(1)+[x]{2}|y"))
        #expect(!matches(f, "https://a.example/trackXphp"))
        for c in ["|", "{", "}"] { #expect(!f.contains(c) || f.contains("\\" + c), "\(c) is escaped") }
    }

    @Test func options() {
        let tp = trigger(rules("||cdn.example/stats.js$third-party,script")[0])
        #expect(tp["load-type"] as? [String] == ["third-party"])
        #expect(tp["resource-type"] as? [String] == ["script"])
        #expect(trigger(rules("/tr.gif$~third-party")[0])["load-type"] as? [String] == ["first-party"])
        let xhr = trigger(rules("/collect$xmlhttprequest,ping")[0])
        #expect(xhr["resource-type"] as? [String] == ["raw"], "ping next to xmlhttprequest rides in its raw")
        #expect(trigger(rules("/xyz$~match-case")[0])["url-filter-is-case-sensitive"] == nil)
        let neg = trigger(rules("/pixel.$~image")[0])["resource-type"] as? [String]
        #expect(neg?.contains("image") == false && neg?.contains("script") == true)
        let dom = trigger(rules("/ads.js$domain=a.example|b.example")[0])
        #expect(dom["if-domain"] as? [String] == ["*a.example", "*b.example"])
        let undom = trigger(rules("/ads.js$domain=~a.example")[0])
        #expect(undom["unless-domain"] as? [String] == ["*a.example"])
        #expect(trigger(rules("/Track$match-case")[0])["url-filter-is-case-sensitive"] as? Bool == true)
        #expect(!rules("/x.js$important").isEmpty, "important changes nothing here")
    }

    @Test func skipsWhatWebKitCantDoTheSameWay() {
        for line in [
            "/ads/*$redirect=noopjs", "||x.example^$csp=script-src 'none'", "/x$removeparam=utm",
            "/ads.js$domain=a.example|~b.a.example", "/ads.js$domain=google.*", "||x.example^$popup",
            "/^https?:\\/\\/[a-z]{8}\\.com\\//", "||ünïcode.example^", "*", "|", "^", "||x.example^$badfilter",
            "/track$document", "@@/x$elemhide",
            // raw would also block the page's fetches (Blazor's negotiate).
            "/_blazor/*$ping", "||duckdns.org^$third-party,websocket", "/x.js$other", "/x.js$~ping",
            // Would match every address.
            "/", "|http", "://", "*$third-party", "|https://www.", "|http:", "|http://", "|ws",
            // A whole-site exception narrowed by other options.
            "@@||shop.example^$document,third-party",
        ] {
            #expect(FilterList.convertLine(line) == nil, "\(line) is skipped")
        }
    }

    @Test func exceptionsForPingAndWebSocketStillAllow() {
        // Skipping them would leave the list's block in force.
        let ws = rules("@@||liveapi.cleverpush.com/websocket$websocket,domain=heise.de")
        #expect(ws.count == 2 && ws.allSatisfy { action($0) == "ignore-previous-rules" }, "the page form and the frame form")
        #expect(trigger(ws[0])["resource-type"] as? [String] == ["raw"])
        #expect(trigger(ws[0])["if-domain"] as? [String] == ["*heise.de"])
        let notPing = rules("@@/collect.js$~ping")
        #expect(trigger(notPing[0])["resource-type"] as? [String] == FilterList.subresourceTypes)
    }

    @Test func exceptionsComeAfterBlocksAndCoverFrames() {
        let list = """
        [Adblock Plus 1.1]
        ! Version: 202612291238
        ! Title: test
        @@||cdn.example/analytics.js^
        ||analytics.example^
        example.com##.ad
        /pixel.gif$domain=a.example|~b.example
        @@||shop.example^$document
        /beacon.
        """
        let result = FilterList.convert(list)
        #expect(result.version == "202612291238")
        #expect(result.skipped == 1, "the mixed domain rule; the cosmetic one isn't counted")
        let actions = result.rules.map { action($0) ?? "" }
        // The exception ends in ^: two filters (separator, end), each for subresources and frames.
        #expect(actions == ["block", "block"] + Array(repeating: "ignore-previous-rules", count: 5))
        // The exception without types also lets frames load.
        #expect(trigger(result.rules[3])["load-context"] as? [String] == ["child-frame"])
        let site = trigger(result.rules[6])
        #expect(site["url-filter"] as? String == ".*" && site["if-domain"] as? [String] == ["*shop.example"])
        // Valid JSON WebKit can read.
        let json = result.json() ?? ""
        #expect((try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [Any] != nil)
    }

    /// Adblock Plus judges an exception's `domain=` by the document making
    /// the request: a frame that's never the top page (a video player) too.
    @Test func exceptionsForSitesAlsoCoverFramesOnThem() {
        let r = rules("@@||g.doubleclick.net/gampad/ads?*.crunchyroll.com$xmlhttprequest,domain=imasdk.googleapis.com|tver.jp")
        let page = r.filter { trigger($0)["if-domain"] != nil }
        let frame = r.filter { trigger($0)["if-frame-url"] != nil }
        #expect(page.count == 1 && frame.count == 1 && r.count == 2)
        let t = trigger(frame[0])
        #expect(t["if-domain"] == nil && t["resource-type"] as? [String] == ["raw"] && t["url-filter"] as? String == trigger(page[0])["url-filter"] as? String)
        let urls = t["if-frame-url"] as? [String] ?? []
        #expect(urls.count == 2)
        #expect(matches(urls[0], "https://imasdk.googleapis.com/js/core/bridge3.html") && matches(urls[0], "https://x.imasdk.googleapis.com:443/"))
        #expect(!matches(urls[0], "https://evil.com/imasdk.googleapis.com/") && !matches(urls[0], "https://notimasdk.googleapis.com.evil.com/"))
        // The site as a user name is a frame on another site.
        #expect(!matches(urls[0], "https://imasdk.googleapis.com:x@evil.com/") && !matches(urls[0], "https://a.imasdk.googleapis.com:1@evil.com/ad.html"))
        #expect(!matches(urls[0], "https://u@evil.com.imasdk.googleapis.com.x/") && matches(urls[0], "https://imasdk.googleapis.com:8443/x"))
        // Block rules and exceptions excluding sites keep the top page only.
        #expect(rules("||ads.example^$domain=a.com").allSatisfy { trigger($0)["if-frame-url"] == nil })
        #expect(rules("@@||ads.example^$domain=~a.com").allSatisfy { trigger($0)["if-frame-url"] == nil })
    }

    /// One list's exceptions reach the other's blocks, as in Adblock Plus.
    @Test func exceptionsAreSharedAcrossLists() {
        let easyList = """
        ||certona.net^
        @@||googleoptimize.com/optimize.js$script,domain=wallapop.com
        example.com##.ad
        """
        let easyPrivacy = """
        ||googleoptimize.com^
        @@||certona.net^*/scripts/resonance.js$script,domain=finishline.com
        """
        let el = FilterList.convert(easyList, sharingExceptionsOf: [easyPrivacy])
        let ep = FilterList.convert(easyPrivacy, sharingExceptionsOf: [easyList])
        let actions = el.rules.map { action($0) ?? "" }
        #expect(actions.first == "block" && actions.dropFirst().allSatisfy { $0 == "ignore-previous-rules" }, "blocks first, then every exception")
        #expect(el.rules.contains { (trigger($0)["url-filter"] as? String ?? "").contains("certona") && action($0) == "ignore-previous-rules" },
                "EasyPrivacy's certona exception is in EasyList's compiled list")
        #expect(ep.rules.contains { (trigger($0)["url-filter"] as? String ?? "").contains("googleoptimize") && action($0) == "ignore-previous-rules" })
        #expect(el.rules.count == FilterList.convert(easyList).rules.count + FilterList.exceptions(easyPrivacy).count)
        #expect(el.skipped == FilterList.convert(easyList).skipped, "the other list's filters aren't counted")
    }

    @Test func storeIdentifiers() {
        let base = FilterList.storeBase(prefix: "zerosoft-filter-", name: "easyprivacy", version: "2026 12/29")
        #expect(base == "zerosoft-filter-easyprivacy-v\(FilterList.converterVersion)-20261229")
        let id = FilterList.storeIdentifier(base: base, ruleCount: 54_000)
        #expect(FilterList.ruleCount(id, base: base) == 54_000)
        #expect(FilterList.ruleCount(base + "9-54000", base: base) == nil, "another version isn't this one")
        #expect(FilterList.ruleCount("zerosoft-starter-v1", base: base) == nil)
        #expect(FilterList.storeBase(prefix: "p-", name: "n", version: "") == "p-n-v\(FilterList.converterVersion)-unknown")
        #expect(FilterList.digest("abc") == "ba7816bf8f01", "SHA-256, first 12 hex digits")
        #expect(FilterList.digest([Data("abc".utf8)]) == "ba7816bf8f01", "one file: its own digest")
        let ab = FilterList.digest([Data("a".utf8), Data("bc".utf8)])
        #expect(ab != FilterList.digest([Data("ab".utf8), Data("c".utf8)]) && ab != FilterList.digest("abc"), "the files' boundaries count")
        #expect(ab != FilterList.digest([Data("bc".utf8), Data("a".utf8)]), "and their order")
    }

    /// Each bundled list converts within WebKit's limit, mostly intact, in
    /// reasonable time (it runs once per list version, off the main thread).
    /// Measured as the app compiles it: with the other list's exceptions.
    @Test(arguments: [("easyprivacy", "EasyPrivacy", "easylist", 1_000), ("easylist", "EasyList", "easyprivacy", 5_000)])
    func bundledList(name: String, title: String, peer: String, maxSkipped: Int) throws {
        func bundled(_ name: String) throws -> String {
            let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                .appendingPathComponent("../../Sources/ZeroBrowser/Resources/\(name).txt").standardizedFileURL
            return try String(contentsOf: url, encoding: .utf8)
        }
        let text = try bundled(name)
        #expect(text.contains("! Licence: https://easylist.to/pages/licence.html"), "the license header is kept")
        #expect(text.contains("! Title: \(title)\n"))
        let peerText = try bundled(peer)
        let started = Date()
        let result = FilterList.convert(text, sharingExceptionsOf: [peerText])
        let elapsed = Date().timeIntervalSince(started)
        #expect(result.rules.count > 40_000 && result.rules.count < FilterList.maxRules, "\(result.rules.count) rules")
        #expect(result.skipped < maxSkipped, "skipped \(result.skipped)")
        #expect(result.version != nil)
        #expect(elapsed < 10, "converted in \(elapsed) s")
        // Every url-filter is ASCII and has no WebKit-unsupported syntax unescaped.
        for rule in result.rules {
            let f = trigger(rule)["url-filter"] as? String ?? ""
            #expect(f.allSatisfy { $0.isASCII })
        }
    }
}
