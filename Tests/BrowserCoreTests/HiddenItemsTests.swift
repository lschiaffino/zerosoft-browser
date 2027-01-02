import Foundation
import Testing
@testable import BrowserCore

@Suite struct HiddenItemsTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    let page = URL(string: "https://www.Example.com/news/1")!
    typealias Step = HiddenItems.Step

    @Test func siteKey() {
        #expect(HiddenItems.siteKey(page) == "example.com")
        #expect(HiddenItems.siteKey(URL(string: "http://example.com:8080/")) == "example.com")
        #expect(HiddenItems.siteKey(URL(string: "https://news.example.com/")) == "news.example.com")
        #expect(HiddenItems.siteKey(URL(string: "http://127.0.0.1:8823/a.html")) == "127.0.0.1")
        #expect(HiddenItems.siteKey(URL(string: "http://[::1]:8080/")) == nil)
        // www. is dropped once, and never to leave another www. host.
        #expect(HiddenItems.siteKey(URL(string: "https://www.www.example.com/")) == "www.www.example.com")
        #expect(HiddenItems.siteKey(URL(string: "file:///tmp/a.html")) == nil)
        #expect(HiddenItems.siteKey(URL(string: "about:blank")) == nil)
        #expect(HiddenItems.siteKey(nil) == nil)
    }

    @Test func selectorShapes() {
        #expect(HiddenItems.selector([Step(tag: "div", id: "promo")]) == "div#promo")
        #expect(HiddenItems.selector([Step(tag: "ASIDE", classes: ["ad", "sticky"], nth: 2), Step(tag: "body")])
                == "body > aside.ad.sticky:nth-of-type(2)")
        // Only the first three classes.
        #expect(HiddenItems.selector([Step(tag: "p", classes: ["a", "b", "c", "d"]), Step(tag: "body")]) == "body > p.a.b.c")
        #expect(HiddenItems.selector([Step(tag: "my-widget", nth: 1), Step(tag: "div", id: "app")]) == "div#app > my-widget:nth-of-type(1)")
    }

    @Test func refusesBadPaths() {
        #expect(HiddenItems.selector([]) == nil)
        #expect(HiddenItems.selector([Step(tag: "body")]) == nil)
        #expect(HiddenItems.selector([Step(tag: "html")]) == nil)
        #expect(HiddenItems.selector([Step(tag: "div"), Step(tag: "html")]) == nil)
        #expect(HiddenItems.selector([Step(tag: "div,body")]) == nil)
        #expect(HiddenItems.selector([Step(tag: "1div")]) == nil)
        #expect(HiddenItems.selector([Step(tag: "div", id: "")]) == nil)
        #expect(HiddenItems.selector([Step(tag: "div", classes: [""])]) == nil)
        #expect(HiddenItems.selector([Step(tag: "div", nth: 0)]) == nil)
        #expect(HiddenItems.selector([Step(tag: "div", id: String(repeating: "x", count: 81))]) == nil)
        #expect(HiddenItems.selector(Array(repeating: Step(tag: "div"), count: 13)) == nil)
        #expect(HiddenItems.selector(Array(repeating: Step(tag: "div", nth: 1), count: 11) + [Step(tag: "body")]) != nil)
        // Not anchored at body or an id: it would match all over the site.
        #expect(HiddenItems.selector([Step(tag: "div", nth: 1)]) == nil)
        #expect(HiddenItems.selector([Step(tag: "div", classes: ["banner"]), Step(tag: "div", nth: 2)]) == nil)
    }

    /// A page chooses its ids and classes: whatever they hold, the selector
    /// keeps one step per element and never gains a list, combinator or
    /// pseudo-class of the page's making.
    @Test func hostileNamesAreEscaped() {
        let evil = [
            "x, body", "x > *", "a{display:none}", "x\"]", "x:not(y)", "*", "a\\", "a b", "1st", "-2", "-", "\n", "é",
        ]
        for name in evil {
            let s = HiddenItems.selector([Step(tag: "div", id: name, classes: [name])])
            #expect(s != nil)
            guard let s else { continue }
            #expect(!s.contains(","), "\(name)")
            #expect(!s.contains(" > "), "\(name)")
            #expect(!s.contains("{") && !s.contains("*") && !s.contains(":") && !s.contains("\""), "\(name)")
            #expect(HiddenItems.isBuiltSelector(s), "\(name) -> \(s)")
        }
        #expect(HiddenItems.cssIdentifier("x, body") == "x\\2c \\20 body")
        #expect(HiddenItems.cssIdentifier("1st") == "\\31 st")
        #expect(HiddenItems.cssIdentifier("-2") == "-\\32 ")
        #expect(HiddenItems.cssIdentifier("-") == "\\2d ")
        #expect(HiddenItems.cssIdentifier("my_id-2") == "my_id-2")
    }

    @Test func hideAndShow() {
        var h = HiddenItems()
        let path = [Step(tag: "div", id: "promo")]
        let r1 = h.hide(path, on: page, at: t0)
        #expect(r1 == "div#promo")
        let again = h.hide(path, on: page, at: t0)
        #expect(again == nil) // already there
        #expect(h.selectors(for: URL(string: "https://example.com/other")) == ["div#promo"])
        #expect(h.count(for: URL(string: "https://news.example.com/")) == 0)
        let r2 = h.hide(path, on: URL(string: "file:///a.html"), at: t0)
        #expect(r2 == nil)
        let r3 = h.showAll(on: page)
        #expect(r3)
        #expect(h.isEmpty)
        let r7 = h.showAll(on: page)
        #expect(!r7)
    }

    /// Undo while picking takes back one item, never another site's.
    @Test func unhideOne() {
        var h = HiddenItems()
        let a = h.hide([Step(tag: "div", id: "promo")], on: page, at: t0)
        let b = h.hide([Step(tag: "div", id: "ad")], on: page, at: t0)
        let other = URL(string: "https://news.example.com/")!
        _ = h.hide([Step(tag: "div", id: "ad")], on: other, at: t0)
        #expect(a == "div#promo" && b == "div#ad")
        let later = t0.addingTimeInterval(60)
        let r1 = h.unhide("div#ad", on: page, at: later)
        #expect(r1)
        #expect(h.selectors(for: page) == ["div#promo"])
        #expect(h.selectors(for: other) == ["div#ad"])
        #expect(h.sites["example.com"]?.changed == later)
        let r2 = h.unhide("div#ad", on: page, at: later)
        #expect(!r2) // already gone
        let r3 = h.unhide("div#promo", on: URL(string: "file:///a.html"), at: later)
        #expect(!r3)
        // The last item takes the site with it.
        let r4 = h.unhide("div#promo", on: page, at: later)
        #expect(r4)
        #expect(h.sites["example.com"] == nil && h.count(for: page) == 0)
        let r5 = h.unhide("div#ad", on: other, at: later)
        #expect(r5 && h.isEmpty && h.rulesJSON() == nil)
    }

    @Test func limits() {
        var h = HiddenItems()
        for i in 1...HiddenItems.maxItemsPerSite { let r = h.hide([Step(tag: "div", nth: i), Step(tag: "body")], on: page, at: t0); #expect(r != nil) }
        let r4 = h.hide([Step(tag: "div", nth: 999), Step(tag: "body")], on: page, at: t0)
        #expect(r4 == nil)
        var many = HiddenItems()
        for i in 0...HiddenItems.maxSites {
            _ = many.hide([Step(tag: "div", id: "a")], on: URL(string: "https://s\(i).example/"), at: t0.addingTimeInterval(Double(i)))
        }
        #expect(many.sites.count == HiddenItems.maxSites)
        #expect(many.count(for: URL(string: "https://s0.example/")) == 0) // the oldest went
    }

    @Test func historyRanges() {
        var h = HiddenItems()
        h.hide([Step(tag: "div", id: "a")], on: URL(string: "https://old.example/"), at: t0)
        h.hide([Step(tag: "div", id: "a")], on: page, at: t0.addingTimeInterval(7200))
        h.removeChanges(since: t0.addingTimeInterval(3600))
        #expect(h.sites.keys.sorted() == ["old.example"])
        let r5 = h.touch(URL(string: "https://old.example/x"), at: t0.addingTimeInterval(4000))
        #expect(r5)
        let r8 = h.touch(URL(string: "https://old.example/x"), at: t0.addingTimeInterval(4100))
        #expect(!r8)
        let r6 = h.expire(now: t0.addingTimeInterval(4000 + 86_400 * 3), keepingDays: 1)
        #expect(r6)
        #expect(h.isEmpty)
    }

    @Test func rules() throws {
        var h = HiddenItems()
        #expect(h.rulesJSON() == nil)
        h.hide([Step(tag: "div", id: "promo")], on: page, at: t0)
        h.hide([Step(tag: "aside", nth: 2), Step(tag: "body")], on: page, at: t0)
        let json = try #require(h.rulesJSON())
        let rules = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: [String: Any]]])
        #expect(rules.count == 1)
        #expect(rules[0]["trigger"]?["if-domain"] as? [String] == ["example.com", "www.example.com"])
        #expect(rules[0]["action"]?["type"] as? String == "css-display-none")
        #expect(rules[0]["action"]?["selector"] as? String == "div#promo, body > aside:nth-of-type(2)")
    }

    @Test func fileFitsWhatDecodeAccepts() throws {
        var h = HiddenItems()
        let long = String(repeating: "x", count: 80)
        for i in 0..<HiddenItems.maxSites {
            for j in 0..<10 {
                _ = h.hide([Step(tag: "div", id: "\(long)\(j)".suffix(80).description, classes: [long, long, long])], on: URL(string: "https://s\(i).example/"), at: t0.addingTimeInterval(Double(i)))
            }
        }
        #expect(try h.encoded().count > HiddenItems.maxFileBytes)
        h.fitFile()
        let data = try h.encoded()
        #expect(data.count <= HiddenItems.maxFileBytes)
        #expect(HiddenItems.decode(data, now: t0.addingTimeInterval(1e6)) != nil)
        #expect(h.count(for: URL(string: "https://s\(HiddenItems.maxSites - 1).example/")) == 10) // the newest stay
    }

    @Test func fileRoundTripAndValidation() throws {
        var h = HiddenItems()
        h.hide([Step(tag: "div", id: "x, body")], on: page, at: t0)
        let back = try #require(HiddenItems.decode(try h.encoded(), now: t0))
        #expect(back == h)
        // A crafted file: bad keys and selectors this type never builds are dropped.
        let crafted = """
        {"version":1,"sites":{
          "example.com":{"changed":\(t0.timeIntervalSince1970),"selectors":["div#ok","body","div, body","*","div:not(x)","div#ok"]},
          "[::1]":{"changed":0,"selectors":["div"]},
          "evil.example/path":{"changed":0,"selectors":["div"]},
          "empty.example":{"changed":0,"selectors":["html > *"]}}}
        """
        let d = try #require(HiddenItems.decode(Data(crafted.utf8), now: t0))
        #expect(d.sites.keys.sorted() == ["example.com"])
        #expect(d.selectors(for: page) == ["div#ok"])
        #expect(!HiddenItems.isBuiltSelector("html"))
        #expect(!HiddenItems.isBuiltSelector("html:nth-of-type(1)"))
        #expect(!HiddenItems.isBuiltSelector("div > html#x"))
        #expect(HiddenItems.isBuiltSelector("htmlx-widget#a"))
        // What a crafted file could hold that this type never builds.
        for bad in ["div#1", "div.-", "div#-1", "body#x", "body.c", "body:nth-of-type(1)", "div:nth-of-type(1)", "div.banner", "div > body"] {
            #expect(!HiddenItems.isBuiltSelector(bad), "\(bad)")
        }
        #expect(HiddenItems.isBuiltSelector("div#\\31 st"))
        #expect(HiddenItems.isBuiltSelector("div#-\\32 "))
        #expect(HiddenItems.isBuiltSelector("body > div#x > p"))
        #expect(HiddenItems.decode(Data(#"{"version":2,"sites":{}}"#.utf8)) == nil)
        #expect(HiddenItems.decode(Data(repeating: 32, count: HiddenItems.maxFileBytes + 1)) == nil)
        // A date in the future is clamped, so it can't dodge expiry.
        let future = #"{"version":1,"sites":{"a.example":{"changed":9999999999,"selectors":["div#a"]}}}"#
        #expect(HiddenItems.decode(Data(future.utf8), now: t0)?.sites["a.example"]?.changed == t0)
    }
}
