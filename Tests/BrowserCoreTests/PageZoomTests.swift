import Foundation
import Testing
@testable import BrowserCore

@Suite struct PageZoomTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func testSiteKey() {
        #expect(SiteZoom.siteKey(URL(string: "https://www.Example.com/a?b")) == "example.com")
        #expect(SiteZoom.siteKey(URL(string: "http://example.com:8080/")) == "example.com:8080")
        #expect(SiteZoom.siteKey(URL(string: "https://docs.example.com/")) == "docs.example.com")
        #expect(SiteZoom.siteKey(URL(string: "about:blank")) == nil)
        #expect(SiteZoom.siteKey(URL(string: "file:///tmp/a.html")) == nil)
        #expect(SiteZoom.siteKey(URL(string: "data:text/html,hi")) == nil)
        #expect(SiteZoom.siteKey(nil) == nil)
        // "www." alone is a host, not a prefix to drop.
        #expect(SiteZoom.siteKey(URL(string: "https://www./")) == "www.")
        // IPv6 keeps brackets and survives the file round trip.
        #expect(SiteZoom.siteKey(URL(string: "http://[::1]:8080/")) == "[::1]:8080")
    }

    @Test func testSteps() {
        #expect(SiteZoom.step(from: 1, by: 1) == 1.1)
        #expect(SiteZoom.step(from: 1, by: -1) == 0.9)
        #expect(SiteZoom.step(from: 3, by: 1) == 3)
        #expect(SiteZoom.step(from: 0.5, by: -1) == 0.5)
        // Between levels (pinch): to the next level that way.
        #expect(SiteZoom.step(from: 1.3, by: 1) == 1.5)
        #expect(SiteZoom.step(from: 1.3, by: -1) == 1.25)
        #expect(SiteZoom.step(from: .nan, by: 1) == 1.1)
        #expect(SiteZoom.step(from: 99, by: -1) == 2.5)
        #expect(SiteZoom.percent(1.25) == "125%")
        #expect(SiteZoom.percent(0.67) == "67%")
    }

    @Test func testSetIsPerSiteAndDefaultIsForgotten() {
        var z = SiteZoom()
        let a = URL(string: "https://example.com/x")!
        do { let r = z.set(1.25, for: a, at: t0); #expect(r) }
        #expect(z.factor(for: URL(string: "https://www.example.com/other")) == 1.25)
        #expect(z.factor(for: URL(string: "https://other.com/")) == 1)
        do { let r = z.set(1.25, for: a, at: t0); #expect(!r) }
        do { let r = z.set(1, for: a, at: t0); #expect(r) }
        #expect(z.isEmpty)
        do { let r = z.set(1.5, for: URL(string: "about:blank"), at: t0); #expect(!r) }
        #expect(z.isEmpty)
        // Out of range is clamped, never stored as is.
        z.set(40, for: a, at: t0)
        #expect(z.factor(for: a) == 3)
    }

    @Test func testClearSinceAndAll() {
        var z = SiteZoom()
        z.set(1.5, for: URL(string: "https://old.com/"), at: t0)
        z.set(1.5, for: URL(string: "https://new.com/"), at: t0.addingTimeInterval(7200))
        z.removeChanges(since: t0.addingTimeInterval(3600))
        #expect(Array(z.sites.keys) == ["old.com"])
        z.removeAll()
        #expect(z.isEmpty)
    }

    @Test func testExpiresLikeHistoryAndVisitsKeepIt() {
        var z = SiteZoom()
        let day = 86_400.0
        z.set(1.5, for: URL(string: "https://old.com/"), at: t0)
        z.set(1.5, for: URL(string: "https://kept.com/"), at: t0)
        let later = t0.addingTimeInterval(Double(History.retentionDays - 1) * day)
        do { let r = z.touch(URL(string: "https://kept.com/x"), at: later); #expect(r) }
        do { let r = z.touch(URL(string: "https://kept.com/x"), at: later.addingTimeInterval(60)); #expect(!r) } // once an hour
        do { let r = z.touch(URL(string: "https://none.com/"), at: later); #expect(!r) }
        z.expire(now: t0.addingTimeInterval(Double(History.retentionDays + 1) * day))
        #expect(Set(z.sites.keys) == ["kept.com"])
    }

    @Test func testExpiresWithHistorysPeriod() {
        var z = SiteZoom()
        let day = 86_400.0
        z.set(1.5, for: URL(string: "https://old.com/"), at: t0)
        z.set(1.25, for: URL(string: "https://today.com/"), at: t0.addingTimeInterval(2 * day - 3600))
        let now = t0.addingTimeInterval(2 * day)
        do { let r = z.expire(now: now, keepingDays: 7); #expect(!r && z.sites.count == 2) }
        do { let r = z.expire(now: now, keepingDays: 1); #expect(r) }
        #expect(Set(z.sites.keys) == ["today.com"])
    }

    @Test func testVisitsWithinTheShortestPeriodKeepTheZoom() {
        var z = SiteZoom()
        z.set(1.5, for: URL(string: "https://hourly.com/"), at: t0)
        // Visited every hour for two days, with "after one day": never expires.
        for h in 1...48 {
            let now = t0.addingTimeInterval(Double(h) * 3600 + 1)
            z.touch(URL(string: "https://hourly.com/"), at: now)
            z.expire(now: now, keepingDays: 1)
        }
        #expect(z.factor(for: URL(string: "https://hourly.com/")) == 1.5)
        #expect(z.countChanged(before: t0.addingTimeInterval(47 * 3600)) == 0)
        #expect(z.countChanged(before: t0.addingTimeInterval(49 * 3600 + 2)) == 1)
    }

    @Test func testDecodeClampsAFutureDate() throws {
        var z = SiteZoom()
        z.set(1.5, for: URL(string: "https://ahead.com/"), at: t0.addingTimeInterval(365 * 86_400))
        var back = try #require(SiteZoom.decode(try z.encoded(), now: t0))
        #expect(back.sites["ahead.com"]?.changed == t0)
        back.expire(now: t0.addingTimeInterval(2 * 86_400), keepingDays: 1)
        #expect(back.isEmpty, "a zoom saved with the clock ahead still expires")
    }

    @Test func testCapDropsOldest() {
        var z = SiteZoom()
        for i in 0..<(SiteZoom.maxSites + 5) {
            z.set(1.25, for: URL(string: "https://s\(i).com/"), at: t0.addingTimeInterval(Double(i)))
        }
        #expect(z.sites.count == SiteZoom.maxSites)
        #expect(z.sites["s0.com"] == nil)
        #expect(z.sites["s\(SiteZoom.maxSites + 4).com"] != nil)
    }

    @Test func testRoundTripAndValidation() throws {
        var z = SiteZoom()
        z.set(1.25, for: URL(string: "https://example.com/"), at: t0)
        z.set(1.5, for: URL(string: "http://[::1]:8080/"), at: t0)
        let back = SiteZoom.decode(try z.encoded(), now: t0)
        #expect(back == z)
        #expect(back?.sites.count == 2)
        let bad = """
        {"version":1,"sites":{"ok.com":{"factor":1.5,"changed":1},"huge.com":{"factor":1e9,"changed":1},
        "neg.com":{"factor":-1,"changed":1},"one.com":{"factor":1,"changed":1},
        "www.x.com":{"factor":1.5,"changed":1},"a/b":{"factor":1.5,"changed":1}}}
        """
        let parsed = SiteZoom.decode(Data(bad.utf8))
        #expect(parsed.map { Set($0.sites.keys) } == ["ok.com"])
        #expect(SiteZoom.decode(Data(#"{"version":2,"sites":{}}"#.utf8)) == nil)
        #expect(SiteZoom.decode(Data("not json".utf8)) == nil)
        #expect(SiteZoom.decode(Data(count: SiteZoom.maxFileBytes + 1)) == nil)
    }

    @Test func testShortcuts() {
        func m(_ c: String?, _ code: UInt16, cmd: Bool = true, shift: Bool = false, other: Bool = false) -> ZoomKey? {
            ZoomKey.match(characters: c, keyCode: code, command: cmd, shift: shift, other: other)
        }
        #expect(m("=", 24) == .zoomIn)
        #expect(m("+", 24, shift: true) == .zoomIn)
        #expect(m("+", 30) == .zoomIn)  // German layout: + is its own key
        #expect(m("-", 27) == .zoomOut)
        #expect(m("0", 29) == .actualSize)
        #expect(m("0", 29, shift: true) == .actualSize) // AZERTY
        #expect(m("+", 69) == .zoomIn)  // keypad
        #expect(m("-", 78) == .zoomOut)
        #expect(m("0", 82) == .actualSize)
        #expect(m("с", 27) == .zoomOut)          // Cyrillic
        #expect(m("ο", 29) == .actualSize)       // Greek
        #expect(m("ß", 27) == nil)               // German: ß is not ⌘−
        #expect(m("¡", 24) == nil)               // Spanish: ¡ is not ⌘+
        #expect(m("´", 24) == nil)               // dead key
        #expect(m("", 24) == nil)                // empty (dead key): left alone
        #expect(m("٠", 29) == .actualSize)       // Arabic digit zero
        #expect(m("०", 29) == .actualSize)       // Devanagari digit zero
        #expect(m("=", 24, cmd: false) == nil)
        #expect(m("=", 24, other: true) == nil)
        #expect(m("1", 18) == nil)
        #expect(m("d", 2) == nil)
    }
}
