import Foundation
import Testing
@testable import BrowserCore

@Suite struct SiteDataTests {
    @Test func aHostMatchesItsOwnRecordOrItsRegistrableDomain() {
        let names = ["example.com", "other.com", "localhost", "127.0.0.1"]
        #expect(SiteData.recordNames(forHost: "example.com", among: names) == ["example.com"])
        #expect(SiteData.recordNames(forHost: "www.example.com", among: names) == ["example.com"])
        #expect(SiteData.recordNames(forHost: "a.b.example.com", among: names) == ["example.com"])
        #expect(SiteData.recordNames(forHost: "localhost", among: names) == ["localhost"])
        #expect(SiteData.recordNames(forHost: "127.0.0.1", among: names) == ["127.0.0.1"])
    }

    @Test func neverALookalikeOrAnUnrelatedSite() {
        let names = ["example.com", "ample.com", "com"]
        #expect(SiteData.recordNames(forHost: "badexample.com", among: ["example.com"]).isEmpty)
        #expect(SiteData.recordNames(forHost: "example.com.evil.net", among: names).isEmpty)
        #expect(SiteData.recordNames(forHost: "example.org", among: names).isEmpty)
        #expect(SiteData.recordNames(forHost: "foo.com", among: ["com"]).isEmpty)
        // Most specific wins: a bare suffix record never takes the site's place.
        #expect(SiteData.recordNames(forHost: "www.example.com", among: names) == ["example.com"])
    }

    @Test func theMostSpecificRecordWinsSoAParentSiteIsKept() {
        let names = ["github.io", "user.github.io"]
        #expect(SiteData.recordNames(forHost: "user.github.io", among: names) == ["user.github.io"])
        #expect(SiteData.recordNames(forHost: "github.io", among: names) == ["github.io"])
        // Only the shared host has data: a user's subdomain never takes it.
        #expect(SiteData.recordNames(forHost: "alice.github.io", among: ["github.io"]).isEmpty)
        #expect(SiteData.recordNames(forHost: "shop.myshopify.com", among: ["MyShopify.com."]).isEmpty)
        #expect(SiteData.siteName(forHost: "alice.github.io", among: ["github.io"]) == "alice.github.io")
    }

    @Test func clearingByNameTakesExactlyTheNamedRecords() {
        let names = ["example.com", "Example.com.", "www.example.com", "other.com"]
        #expect(SiteData.recordNames(named: "example.com", among: names) == ["example.com", "Example.com."])
        #expect(SiteData.recordNames(named: "", among: names).isEmpty)
        #expect(SiteData.recordNames(named: "missing.com", among: names).isEmpty)
    }

    @Test func ipAddressesOnlyMatchThemselves() {
        #expect(SiteData.recordNames(forHost: "10.0.0.1", among: ["0.0.1", "0.1", "1"]).isEmpty)
        #expect(SiteData.recordNames(forHost: "::1", among: ["::1", "1"]) == ["::1"])
        #expect(SiteData.recordNames(forHost: "[::1]", among: ["::1"]) == ["::1"])
    }

    @Test func caseTrailingDotsAndDuplicates() {
        #expect(SiteData.recordNames(forHost: "WWW.Example.COM.", among: ["example.com"]) == ["example.com"])
        #expect(SiteData.recordNames(forHost: "example.com", among: ["Example.com", "example.com."]) == ["Example.com", "example.com."])
        #expect(SiteData.recordNames(forHost: "", among: ["example.com", ""]).isEmpty)
        #expect(SiteData.recordNames(forHost: "example.com", among: []).isEmpty)
    }

    @Test func siteNameFallsBackToTheHost() {
        #expect(SiteData.siteName(forHost: "www.example.com", among: ["example.com"]) == "example.com")
        #expect(SiteData.siteName(forHost: "News.Example.org", among: []) == "news.example.org")
    }

    @Test func summaryNamesWhatIsStored() {
        #expect(SiteData.summary(types: [], isPrivate: false) == "No cookies or site data on this Mac.")
        #expect(SiteData.summary(types: ["WKWebsiteDataTypeCookies"], isPrivate: false) == "Cookies stored on this Mac.")
        #expect(SiteData.summary(types: ["WKWebsiteDataTypeCookies", "WKWebsiteDataTypeLocalStorage"], isPrivate: true)
                == "Cookies and stored data stored in this private window.")
        #expect(SiteData.summary(types: ["WKWebsiteDataTypeDiskCache", "WKWebsiteDataTypeIndexedDBDatabases", "WKWebsiteDataTypeCookies"], isPrivate: false)
                == "Cookies, stored data and cached files stored on this Mac.")
        // Not the site's own data: doesn't count.
        #expect(SiteData.summary(types: ["WKWebsiteDataTypeHashSalt"], isPrivate: false) == "No cookies or site data on this Mac.")
    }

    @Test func clearingIsOfferedOnlyForWebPagesWithAHost() {
        #expect(SiteData.canClear(url: URL(string: "https://example.com/a")))
        #expect(SiteData.canClear(url: URL(string: "http://127.0.0.1:8080/")))
        #expect(!SiteData.canClear(url: URL(string: "file:///tmp/a.html")))
        #expect(!SiteData.canClear(url: URL(string: "about:blank")))
        #expect(!SiteData.canClear(url: URL(string: "data:text/html,hi")))
        #expect(!SiteData.canClear(url: nil))
    }

    @Test func manageListMergesFiltersAndSorts() {
        let c: Set<String> = ["WKWebsiteDataTypeCookies"], ls: Set<String> = ["WKWebsiteDataTypeLocalStorage"]
        let rows = SiteData.rows([
            (name: "Example.com", types: c), (name: "example.com.", types: ls),
            (name: "apple.com", types: ["WKWebsiteDataTypeDiskCache"]),
            (name: "salt.test", types: ["WKWebsiteDataTypeHashSalt"]), // keeps nothing of its own
            (name: "", types: c),
            (name: "[::1]", types: c),
        ])
        #expect(rows.map(\.name) == ["::1", "apple.com", "example.com"])
        #expect(rows[2].kinds == [.cookies, .storage] && rows[2].detail == "Cookies and stored data")
        #expect(rows[1].detail == "Cached files")
        #expect(SiteData.rows([(name: "a.com", types: c.union(ls).union(["WKWebsiteDataTypeDiskCache"]))])[0].detail
                == "Cookies, stored data and cached files")
    }

    @Test func manageSearchIsCaseInsensitiveAndBlankMatchesAll() {
        let c: Set<String> = ["WKWebsiteDataTypeCookies"]
        let all: [(name: String, types: Set<String>)] = [(name: "localhost", types: c), (name: "127.0.0.1", types: c), (name: "github.com", types: c)]
        #expect(SiteData.rows(all, matching: " LOCAL ").map(\.name) == ["localhost"])
        #expect(SiteData.rows(all, matching: "").count == 3)
        #expect(SiteData.rows(all, matching: "   ").count == 3)
        #expect(SiteData.rows(all, matching: "nothing").isEmpty)
    }

    @Test func removingRowsTakesExactlyTheirRecords() {
        let all = ["example.com", "Example.com.", "badexample.com", "sub.example.com", "localhost"]
        #expect(SiteData.recordNames(forRows: ["example.com"], among: all) == ["example.com", "Example.com."])
        #expect(SiteData.recordNames(forRows: ["example.com", "localhost"], among: all) == ["example.com", "Example.com.", "localhost"])
        #expect(SiteData.recordNames(forRows: [], among: all).isEmpty)
    }
}
