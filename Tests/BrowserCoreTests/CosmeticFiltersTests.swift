import Foundation
import Testing
@testable import BrowserCore

@Suite struct CosmeticFiltersTests {
    private func trigger(_ rule: [String: Any]) -> [String: Any] { rule["trigger"] as? [String: Any] ?? [:] }
    private func action(_ rule: [String: Any]) -> [String: Any] { rule["action"] as? [String: Any] ?? [:] }
    private func selector(_ rule: [String: Any]) -> String? { action(rule)["selector"] as? String }
    private func hides(_ rules: [[String: Any]]) -> [[String: Any]] { rules.filter { action($0)["type"] as? String == "css-display-none" } }

    @Test func genericAndSiteSpecific() {
        let r = CosmeticFilters.convert("""
        [Adblock Plus 2.0]
        ! comment
        ##.ad-banner
        ###top-ad
        ##.ad-banner
        example.com,news.example.org##.sponsor
        ~example.com##.promo
        ||ads.example.com^$third-party
        """)
        let rules = r.rules
        #expect(r.skipped == 0)
        #expect(rules.count == 4, "the duplicate is dropped, the network filter ignored")
        #expect(selector(rules[0]) == ".ad-banner" && trigger(rules[0]).count == 3 && trigger(rules[0])["url-filter"] as? String == ".*")
        #expect(rules.allSatisfy { trigger($0)["load-context"] as? [String] == ["top-frame"] }, "the page, not the frames in it")
        #expect(rules.allSatisfy { trigger($0)["resource-type"] as? [String] == ["document"] },
                "on the page's own load: a page exception matched by address isn't undone by a load from elsewhere")
        #expect(selector(rules[1]) == "#top-ad")
        #expect(selector(rules[2]) == ".promo" && trigger(rules[2])["unless-domain"] as? [String] == ["*example.com"])
        #expect(selector(rules[3]) == ".sponsor" && trigger(rules[3])["if-domain"] as? [String] == ["*example.com", "*news.example.org"],
                "site-specific rules come after the generic ones")
    }

    @Test func exceptions() {
        let r = CosmeticFilters.convert("""
        ##.ad
        ##.everywhere
        a.com,b.com##.box
        b.com#@#.box
        a.com#@#.ad
        #@#.everywhere
        c.com##.gone
        c.com#@#.gone
        ##.wild
        google.*#@#.wild
        ##.notsite
        ~a.com#@#.notsite
        """)
        let byselector = Dictionary(hides(r.rules).map { (selector($0)!, trigger($0)) }, uniquingKeysWith: { a, _ in a })
        #expect(byselector[".ad"]?["unless-domain"] as? [String] == ["*a.com"], "a.com is taken out of the generic rule")
        #expect(byselector[".everywhere"] == nil, "an exception without sites drops the selector")
        #expect(byselector[".box"]?["if-domain"] as? [String] == ["*a.com"], "b.com is taken out of the specific rule")
        #expect(byselector[".gone"] == nil, "no site left")
        #expect(byselector[".wild"] == nil, "an exception that can't be said drops the selector: hiding less, never more")
        #expect(byselector[".notsite"] == nil)
        #expect(r.skipped == 2)
    }

    @Test func siteExceptionsAndSubdomains() {
        let r = CosmeticFilters.convert("""
        sub.a.com,b.com##.x
        a.com#@#.x
        c.com,d.com##.y
        news.c.com#@#.y
        """)
        let byselector = Dictionary(hides(r.rules).map { (selector($0)!, trigger($0)) }, uniquingKeysWith: { a, _ in a })
        #expect(byselector[".x"]?["if-domain"] as? [String] == ["*b.com"], "an exception on a.com covers sub.a.com")
        #expect(byselector[".y"] == nil, "an exception on a subdomain of a hiding site can't be said: not hidden")
        #expect(CosmeticFilters.covers("*a.com", "*sub.a.com") && CosmeticFilters.covers("*a.com", "*a.com"))
        #expect(!CosmeticFilters.covers("*a.com", "*ba.com") && !CosmeticFilters.covers("*sub.a.com", "*a.com"))
    }

    @Test func pageWideExceptions() {
        let r = CosmeticFilters.convert("""
        ##.ad
        site.com##.sidebar-ad
        @@||generic.com^$generichide
        @@||all.com^$elemhide
        @@||whole.com^$document
        @@||ads.com/path^$generichide
        @@||thing.com^$generichide,domain=x.com
        @@://127.0.0.1$generichide
        @@$generichide,domain=a.com|b.com
        @@$generichide
        @@||x.com^$generichide,~third-party
        @@||plain.com^$script
        """)
        let kinds = r.rules.map { action($0)["type"] as? String ?? "" }
        #expect(kinds == ["css-display-none"] + Array(repeating: "ignore-previous-rules", count: 6)
                + ["css-display-none"] + Array(repeating: "ignore-previous-rules", count: 2),
                "generichide comes before the site-specific rules, elemhide and document after all of them: \(kinds)")
        let ignores = r.rules.filter { action($0)["type"] as? String == "ignore-previous-rules" }.map(trigger)
        let filters = ignores.map { $0["url-filter"] as? String ?? "" }
        #expect(matches(filters[0], "https://www.generic.com/page") && !matches(filters[0], "https://notgeneric.com/"))
        #expect(filters[1].hasPrefix("^[^:]+://+([^/]+\\.)?ads\\.com/path") && filters.count == 8, "a path: the separator and the end of the address")
        #expect(ignores[3]["if-domain"] as? [String] == ["*x.com"])
        #expect(matches(filters[4], "http://127.0.0.1:8807/index.html") && !matches(filters[4], "http://example.com/"))
        #expect(filters[5] == ".*" && ignores[5]["if-domain"] as? [String] == ["*a.com", "*b.com"])
        #expect(matches(filters[6], "https://all.com/") && matches(filters[7], "https://sub.whole.com/x"))
        #expect(r.skipped == 2, "no pattern and no sites, or another option: skipped")
    }

    private func matches(_ filter: String, _ url: String) -> Bool {
        let re = try! NSRegularExpression(pattern: filter, options: [.caseInsensitive])
        return re.firstMatch(in: url, range: NSRange(url.startIndex..., in: url)) != nil
    }

    @Test func skipsWhatWebKitCantDoTheSameWay() {
        let r = CosmeticFilters.convert("""
        example.com#?#div:-abp-has(.ad)
        example.com##div:has-text(Sponsored)
        example.com##+js(abort-on-property-read, ads)
        example.com#$#abort-on-property-read ads
        example.com##^script:has-text(ad)
        google.*##.ad
        a.com,~b.a.com##.mixed
        ##.a, .b
        ##div[class="x"
        ##.ok:has(> .sponsored)
        ##a[href^="https://ads.example/"]
        """)
        let selectors = hides(r.rules).compactMap(selector)
        #expect(selectors == [".ok:has(> .sponsored)", "a[href^=\"https://ads.example/\"]"], "\(selectors)")
        #expect(r.skipped == 9)
    }

    @Test func safeSelectors() {
        #expect(CosmeticFilters.isSafeSelector("div[id^=\"div-gpt-ad\"]"))
        #expect(CosmeticFilters.isSafeSelector("a[href*=\",\"]"), "a comma inside quotes is fine")
        #expect(!CosmeticFilters.isSafeSelector(".a{display:block}"))
        #expect(!CosmeticFilters.isSafeSelector(".a /* x */"))
        #expect(!CosmeticFilters.isSafeSelector("div:contains(ad)"))
        #expect(!CosmeticFilters.isSafeSelector("div)"))
    }

    /// The bundled EasyList's hiding parts convert well under WebKit's limit.
    @Test func bundledEasyList() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Sources/ZeroBrowser/Resources/easylist.txt").standardizedFileURL
        let text = try String(contentsOf: url, encoding: .utf8)
        let all = CosmeticFilters.convert(text)
        let specific = CosmeticFilters.convert(text, part: .siteSpecific)
        let generic = CosmeticFilters.convert(text, part: .generic)
        #expect(all.rules.count > 15_000 && all.rules.count < FilterList.maxRules, "\(all.rules.count) rules")
        #expect(specific.rules.count > 5_000 && generic.rules.count > 10_000, "\(specific.rules.count) + \(generic.rules.count)")
        #expect(all.skipped < 2_000, "skipped \(all.skipped)")
        #expect(specific.json() != nil && generic.json() != nil)
    }

    @Test func partsSplitGenericFromSiteSpecific() {
        let text = """
        ##.ad
        site.com##.sidebar-ad
        @@||generic.com^$generichide
        @@||all.com^$elemhide
        """
        let kinds = { (r: CosmeticFilters.Result) in r.rules.map { self.selector($0) ?? (self.action($0)["type"] as? String ?? "") } }
        #expect(kinds(CosmeticFilters.convert(text, part: .generic)) == [".ad", "ignore-previous-rules", "ignore-previous-rules"],
                "generic hides, its generichide exception, then elemhide")
        #expect(kinds(CosmeticFilters.convert(text, part: .siteSpecific)) == [".sidebar-ad", "ignore-previous-rules"],
                "site-specific hides, then elemhide; no generichide")
    }
}
