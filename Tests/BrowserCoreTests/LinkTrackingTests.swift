import Foundation
import Testing
@testable import BrowserCore

@Suite struct LinkTrackingTests {
    private func u(_ s: String) -> URL { URL(string: s)! }
    private func cleaned(_ s: String) -> String? { LinkTracking.clean(u(s))?.url.absoluteString }

    @Test func removesClickIDsAndKeepsEverythingElse() {
        #expect(cleaned("https://shop.example/p?fbclid=IwAR0abc") == "https://shop.example/p")
        #expect(cleaned("https://shop.example/p?id=7&gclid=Cj0K&color=red") == "https://shop.example/p?id=7&color=red")
        #expect(cleaned("https://shop.example/p?gclid=1&id=7#reviews") == "https://shop.example/p?id=7#reviews")
        #expect(cleaned("https://shop.example/p?msclkid=a&fbclid=b#top") == "https://shop.example/p#top")
        #expect(LinkTracking.clean(u("https://shop.example/p?id=7&gclid=x&fbclid=y"))?.removed == ["gclid", "fbclid"])
        // Order, encoding and repeated keys of the rest are untouched.
        #expect(cleaned("https://a.example/s?q=caf%C3%A9+au+lait&q=2&mc_eid=9&x=%26") == "https://a.example/s?q=caf%C3%A9+au+lait&q=2&x=%26")
        // A port, a path with an encoded slash, http.
        #expect(cleaned("http://127.0.0.1:8790/a%2Fb/?twclid=1&k") == "http://127.0.0.1:8790/a%2Fb/?k")
    }

    @Test func namesAreMatchedWholeAndCaseInsensitively() {
        #expect(cleaned("https://a.example/?FBCLID=1") == "https://a.example/")
        #expect(cleaned("https://a.example/?%66bclid=1&a=1") == "https://a.example/?a=1") // %66 = f
        #expect(cleaned("https://a.example/?_hsenc=x&__hstc=y&hsCtaTracking=z") == "https://a.example/")
        // Not the same name: kept.
        #expect(LinkTracking.clean(u("https://a.example/?fbclidx=1")) == nil)
        #expect(LinkTracking.clean(u("https://a.example/?xfbclid=1")) == nil)
        #expect(LinkTracking.clean(u("https://a.example/?q=fbclid")) == nil)
        // A value-less flag is a parameter too.
        #expect(cleaned("https://a.example/?gclid&a=1") == "https://a.example/?a=1")
    }

    @Test func campaignTagsAndOtherParametersStay() {
        for s in ["https://a.example/?utm_source=news&utm_campaign=jan", "https://a.example/?ref=hn",
                  "https://a.example/?s=abc&si=xyz", "https://a.example/", "https://a.example/?",
                  "https://a.example/#fbclid=1", "https://a.example/p#x?gclid=1"] {
            #expect(LinkTracking.clean(u(s)) == nil, "\(s)")
        }
    }

    @Test func onlyWebAddresses() {
        #expect(LinkTracking.clean(u("about:blank?fbclid=1")) == nil)
        #expect(LinkTracking.clean(u("file:///tmp/a.html?fbclid=1")) == nil)
        #expect(LinkTracking.clean(u("data:text/html,x?fbclid=1")) == nil)
        #expect(LinkTracking.clean(u("blob:https://a.example/uuid?fbclid=1")) == nil)
        #expect(cleaned("HTTPS://a.example/?gclid=1") != nil)
    }

    @Test func emptySeparatorsLeftAlone() {
        #expect(cleaned("https://a.example/?&fbclid=1&") == "https://a.example/")
        #expect(cleaned("https://a.example/?a=1&&fbclid=1") == "https://a.example/?a=1&")
    }

    @Test func cleanedAddressIsClean() {
        // No loop: what comes out never asks to be cleaned again.
        for s in ["https://a.example/?fbclid=1&fbclid=2", "https://a.example/?gclid=1&%67clid=2&b=3"] {
            let once = LinkTracking.clean(u(s))!.url
            #expect(LinkTracking.clean(once) == nil, "\(s)")
        }
    }

    @Test func whichNavigationsApply() {
        #expect(LinkTracking.applies(method: "GET", isFormOrReloadOrHistory: false))
        #expect(LinkTracking.applies(method: nil, isFormOrReloadOrHistory: false))
        #expect(!LinkTracking.applies(method: "POST", isFormOrReloadOrHistory: false))
        #expect(!LinkTracking.applies(method: "GET", isFormOrReloadOrHistory: true))
    }

    @Test func loopGuardLetsARedirectLoopThrough() {
        var g = LinkTracking.LoopGuard()
        let a = u("https://a.example/?gclid=1"), b = u("https://b.example/?fbclid=2")
        var r = g.shouldClean(a, now: 100); #expect(r)
        // The site answered the clean address with the tracked one again: once as written.
        r = g.shouldClean(a, now: 101); #expect(!r)
        // Then it is cleaned again (a later click), and other addresses always are.
        r = g.shouldClean(a, now: 102); #expect(r)
        r = g.shouldClean(b, now: 102.5); #expect(r)
        r = g.shouldClean(a, now: 103); #expect(r)
        // Long after: a new visit, cleaned.
        r = g.shouldClean(a, now: 103 + LinkTracking.LoopGuard.window); #expect(r)
    }

    @Test func fragmentJumpsAreNotLoads() {
        let here = u("https://a.example/p?gclid=1")
        #expect(LinkTracking.isFragmentOnly(u("https://a.example/p?gclid=1#reviews"), from: here))
        #expect(LinkTracking.isFragmentOnly(u("https://a.example/p?gclid=1#b"), from: u("https://a.example/p?gclid=1#a")))
        #expect(!LinkTracking.isFragmentOnly(u("https://a.example/p?gclid=1"), from: here)) // no #: a load
        #expect(!LinkTracking.isFragmentOnly(u("https://a.example/q?gclid=1#x"), from: here))
        #expect(!LinkTracking.isFragmentOnly(u("https://a.example/p?gclid=1#x"), from: nil))
    }

    @Test func summary() {
        #expect(LinkTracking.summary(removed: []) == nil)
        #expect(LinkTracking.summary(removed: ["fbclid"]) == "Tracking removed from the link: fbclid.")
        #expect(LinkTracking.summary(removed: ["gclid", "fbclid", "gclid"]) == "Tracking removed from the link: gclid and fbclid.")
        #expect(LinkTracking.summary(removed: ["a", "b", "c", "d", "e"]) == "Tracking removed from the link: a, b, c and 2 more.")
    }
}
