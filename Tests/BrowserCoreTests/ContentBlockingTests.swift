import Foundation
import Testing
@testable import BrowserCore

@Suite struct ContentBlockingTests {
    @Test func offPerSiteOnly() {
        var ex = BlockingExceptions()
        let page = URL(string: "https://News.Example.com./story?id=1")
        #expect(!ex.isOff(forPage: page))
        let changed = ex.set(off: true, forPage: page)
        #expect(changed)
        #expect(ex.isOff(forPage: URL(string: "https://news.example.com/other")), "the whole site, any page, case and dot folded")
        #expect(ex.isOff(forPage: URL(string: "http://news.example.com/")), "http and https are the same site")
        #expect(!ex.isOff(forPage: URL(string: "https://example.com/")), "not the parent domain")
        #expect(!ex.isOff(forPage: URL(string: "https://evil.news.example.com/")), "not a subdomain")
        #expect(!ex.isOff(forPage: URL(string: "https://news.example.com:8443/")), "another port is another site")
        #expect(ex.sites == ["news.example.com"])
        let back = ex.set(off: false, forPage: URL(string: "https://news.example.com/x"))
        #expect(back)
        #expect(!ex.isOff(forPage: page) && ex.sites.isEmpty)
    }

    @Test func onlyWebPagesCanBeExcepted() {
        var ex = BlockingExceptions()
        for s in ["about:blank", "file:///etc/hosts", "data:text/html,hi", "javascript:alert(1)", "https://", "ftp://example.com/"] {
            let changed = ex.set(off: true, forPage: URL(string: s))
            #expect(!changed, "\(s)")
        }
        let none = ex.set(off: true, forPage: nil)
        #expect(!none)
        #expect(ex.sites.isEmpty)
        #expect(!ex.isOff(forPage: nil) && !ex.isOff(forPage: URL(string: "about:blank")))
        #expect(BlockingExceptions.site(URL(string: "http://127.0.0.1:8810/index.html")) == "127.0.0.1:8810")
        #expect(BlockingExceptions.site(URL(string: "https://[::1]:8443/")) == "[::1]:8443")
    }

    @Test func privateWindowStartsBlockingEverywhere() {
        var ex = BlockingExceptions()
        ex.set(off: true, forPage: URL(string: "https://example.com/"))
        let priv = ex.forPrivateWindow()
        #expect(priv.sites.isEmpty && !priv.isOff(forPage: URL(string: "https://example.com/")))
        #expect(ex.isOff(forPage: URL(string: "https://example.com/")), "the normal set is untouched")
    }

    @Test func popoverWording() {
        #expect(BlockingStatus.summary(blocked: 0, off: false, siteOff: false, isPrivate: false) == "Nothing blocked on this page.")
        #expect(BlockingStatus.summary(blocked: 1, off: false, siteOff: false, isPrivate: false) == "1 tracker or ad blocked on this page.")
        #expect(BlockingStatus.summary(blocked: 12, off: false, siteOff: false, isPrivate: true) == "12 trackers and ads blocked on this page.")
        #expect(BlockingStatus.summary(blocked: 999, off: false, siteOff: false, isPrivate: false) == "999 trackers and ads blocked on this page.")
        #expect(BlockingStatus.summary(blocked: 1000, off: false, siteOff: false, isPrivate: false) == "999+ trackers and ads blocked on this page.")
        #expect(BlockingStatus.summary(blocked: 5, off: true, siteOff: true, isPrivate: false) == "Blocking is off for this site until you quit.")
        #expect(BlockingStatus.summary(blocked: 0, off: true, siteOff: true, isPrivate: true) == "Blocking is off for this site until you close this private window.")
        #expect(BlockingStatus.summary(blocked: 0, off: true, siteOff: false, isPrivate: false) == "Blocking is off on this page until it reloads.",
                "turned back on in another tab: this page says what it loaded with")
        #expect(BlockingStatus.summary(blocked: 2, off: false, siteOff: true, isPrivate: false) == "2 trackers and ads blocked on this page.",
                "turned off in another tab: this page was still blocked")
        #expect(BlockingStatus.toggleTitle(off: false) == "Turn Off Blocking for This Site")
        #expect(BlockingStatus.toggleTitle(off: true) == "Turn On Blocking for This Site")
        #expect(BlockingStatus.adding(3) == 4 && BlockingStatus.adding(Int.max) == Int.max)
    }
}
