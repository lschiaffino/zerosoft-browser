import Foundation
import Testing
@testable import BrowserCore

@Suite struct TrackerReportTests {
    @Test func sitesGroupAPagesOwnHosts() {
        #expect(TrackerReport.site(ofHost: "www.cnn.com") == "cnn.com")
        #expect(TrackerReport.site(ofHost: "edition.static.CNN.com.") == "cnn.com")
        #expect(TrackerReport.site(ofHost: "www.news.bbc.co.uk") == "bbc.co.uk")
        #expect(TrackerReport.site(ofHost: "g1.globo.com.br") == "globo.com.br")
        #expect(TrackerReport.site(ofHost: "cdn.example.io") == "example.io")
        #expect(TrackerReport.site(ofHost: "example.com") == "example.com")
        #expect(TrackerReport.site(ofHost: "127.0.0.1") == "127.0.0.1")
        #expect(TrackerReport.site(ofHost: "::1") == "::1")
        #expect(TrackerReport.site(ofHost: "localhost") == "localhost")
    }

    @Test func pageCountsThirdPartyRequests() {
        let p = TrackerReport.page(url: URL(string: "https://www.news.example/story")!, requestURLs: [
            "https://static.news.example/app.js",
            "https://www.google-analytics.com/collect?v=1",
            "https://www.google-analytics.com/collect?v=2",
            "https://cdn.other.example/font.woff2",
            "data:image/png;base64,AAAA",
            "blob:https://www.news.example/1234",
            "not a url",
        ], blocked: 3)
        #expect(p.requests == 4, "http(s) only")
        #expect(p.thirdParty == 3)
        #expect(p.thirdPartySites == 2)
        #expect(p.blocked == 3 && p.loaded)
    }

    @Test func totalsAndChange() {
        let a = TrackerReport.Page(url: "a", requests: 10, thirdParty: 6, thirdPartySites: 3, blocked: 1, loaded: true)
        let b = TrackerReport.Page(url: "b", requests: 20, thirdParty: 4, thirdPartySites: 2, blocked: 5, loaded: true)
        let failed = TrackerReport.Page(url: "c", requests: 0, thirdParty: 0, thirdPartySites: 0, blocked: 0, loaded: false)
        let t = TrackerReport.totals([a, b, failed])
        #expect(t.pages == 2 && t.requests == 30 && t.thirdParty == 10 && t.thirdPartySites == 5 && t.blocked == 6)
        #expect(TrackerReport.change(from: 200, to: 50) == -75)
        #expect(TrackerReport.change(from: 0, to: 5) == nil)
    }

    @Test func siteListSkipsCommentsAndNonWebLines() {
        let list = """
        # news
        https://www.example.com/

        ftp://files.example.com/
        file:///etc/passwd
        javascript:alert(1)
          http://other.example/path
        """
        #expect(TrackerReport.sites(fromList: list).map(\.absoluteString) == ["https://www.example.com/", "http://other.example/path"])
    }
}
