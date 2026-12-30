import Foundation
import Testing
@testable import BrowserCore

@Suite struct HistoryTests {
    let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
    func u(_ s: String) -> URL { URL(string: s)! }
    func daysAgo(_ d: Double) -> Date { now.addingTimeInterval(-d * 86_400) }

    @Test func recordsOnlyWebURLsWithoutSecretsOrFragments() {
        var h = History()
        let ok = h.record(u("https://bob:pw@example.com/cb?code=abc&lang=es#top"), title: "Ex", typed: false, at: now)
        #expect(ok)
        #expect(h.entries.keys.sorted() == ["https://example.com/cb?lang=es"])
        for bad in ["about:blank", "file:///etc/passwd", "data:text/html,hi", "javascript:alert(1)", "blob:https://a.test/1"] {
            let stored = h.record(u(bad), title: nil, typed: true, at: now)
            #expect(!stored, "\(bad)")
        }
        let storedNil = h.record(nil, title: nil, typed: false, at: now)
        #expect(!storedNil)
        // Same page, other fragment: one entry, two visits.
        h.record(u("https://example.com/cb?lang=es#bottom"), title: nil, typed: true, at: now)
        let e = h.entries["https://example.com/cb?lang=es"]
        #expect(e?.visits == 2 && e?.typed == 1 && e?.title == "Ex")
    }

    @Test func titlesAreCleanedAndCapped() {
        var h = History()
        h.record(u("https://a.test/"), title: "Line1\nLine2\u{202E}evil", typed: false, at: now)
        #expect(h.entries["https://a.test/"]?.title == "Line1 Line2 evil")
        h.updateTitle(u("https://a.test/#x"), title: String(repeating: "t", count: 1000))
        #expect(h.entries["https://a.test/"]?.title?.count == History.maxTitleLength)
        h.updateTitle(u("https://a.test/"), title: "   ")   // empty title keeps the old one
        #expect(h.entries["https://a.test/"]?.title?.count == History.maxTitleLength)
        h.updateTitle(u("https://never-visited.test/"), title: "X") // no entry created
        #expect(h.count == 1)
    }

    @Test func emptyQueryShowsNothing() {
        var h = History()
        h.record(u("https://github.com/"), title: "GitHub", typed: true, at: now)
        #expect(h.suggestions(for: "", now: now).isEmpty)
        #expect(h.suggestions(for: "   ", now: now).isEmpty)
        #expect(h.inlineCompletion(for: "", now: now) == nil)
    }

    @Test func rankingPrefersHostPrefixFrequencyTypedAndRecency() {
        var h = History()
        for _ in 0..<3 { h.record(u("https://www.github.com/"), title: "GitHub", typed: false, at: now) }
        h.record(u("https://news.test/git-tips"), title: "Git tips", typed: false, at: now)
        for _ in 0..<10 { h.record(u("https://old.test/legit"), title: "Old", typed: false, at: daysAgo(60)) }
        let s = h.suggestions(for: "git", now: now).map(\.url)
        #expect(s.first == "https://www.github.com/")
        #expect(Set(s) == ["https://www.github.com/", "https://news.test/git-tips", "https://old.test/legit"])
        // Old but frequent (10 × 0.3 = 3) beats a one-visit word-prefix match (1 × 1.5).
        #expect(s[1] == "https://old.test/legit")
        // Typed visits count double.
        var t = History()
        t.record(u("https://a.test/x"), title: "page", typed: true, at: now)
        t.record(u("https://b.test/x"), title: "page", typed: false, at: now)
        t.record(u("https://b.test/x"), title: "page", typed: false, at: now)
        #expect(t.suggestions(for: "page", now: now).first?.url == "https://a.test/x")
    }

    @Test func allTermsMustMatchUrlOrTitle() {
        var h = History()
        h.record(u("https://docs.swift.org/concurrency"), title: "Concurrency — The Swift Language", typed: false, at: now)
        h.record(u("https://swift.org/"), title: "Swift.org", typed: false, at: now)
        #expect(h.suggestions(for: "swift concurrency", now: now).map(\.url) == ["https://docs.swift.org/concurrency"])
        #expect(h.suggestions(for: "SWIFT LANGUAGE", now: now).count == 1)
        #expect(h.suggestions(for: "https://www.swift.org", now: now).first?.url == "https://swift.org/")
        #expect(h.suggestions(for: "kotlin", now: now).isEmpty)
        #expect(h.suggestions(for: "swift", limit: 1, now: now).count == 1)
    }

    @Test func inlineCompletionCompletesWholeHostsOnly() {
        var h = History()
        h.record(u("https://www.github.com/apple/swift"), title: nil, typed: false, at: now)
        h.record(u("https://github.com/"), title: nil, typed: true, at: now)
        h.record(u("https://gitlab.com/"), title: nil, typed: true, at: now)
        #expect(h.inlineCompletion(for: "git", now: now) == "hub.com")
        #expect(h.inlineCompletion(for: "GitL", now: now) == "ab.com")
        #expect(h.inlineCompletion(for: "https://www.gith", now: now) == "ub.com")
        #expect(h.inlineCompletion(for: "github.com", now: now) == nil)   // already complete
        #expect(h.inlineCompletion(for: "github.com/ap", now: now) == nil) // paths are not completed
        #expect(h.inlineCompletion(for: "git hub", now: now) == nil)
        #expect(h.inlineCompletion(for: "hub", now: now) == nil)           // only prefixes
    }

    @Test func internationalNamesReadAsWrittenLookalikesStayPunycode() {
        var h = History()
        h.record(u("https://www.xn--mnchen-3ya.de/stadt?q=1"), title: "Stadt", typed: true, at: now)
        h.record(u("https://xn--espaa-rta.es/"), title: nil, typed: false, at: now)
        h.record(u("https://xn--pple-43d.com/login"), title: "Sign in", typed: true, at: now) // Cyrillic а
        #expect(h.entries["https://www.xn--mnchen-3ya.de/stadt?q=1"]?.display == "münchen.de/stadt?q=1")
        #expect(h.entries["https://xn--espaa-rta.es/"]?.display == "españa.es")
        #expect(h.entries["https://xn--pple-43d.com/login"]?.display == "xn--pple-43d.com/login")
        // Typing the name as written finds it and completes it.
        #expect(h.suggestions(for: "münchen", now: now).first?.url == "https://www.xn--mnchen-3ya.de/stadt?q=1")
        #expect(h.suggestions(for: "españa", now: now).count == 1)
        #expect(h.inlineCompletion(for: "münch", now: now) == "en.de")
        #expect(h.inlineCompletion(for: "xn--mnch", now: now) == "en-3ya.de")
        // The lookalike never shows or completes as "apple".
        #expect(h.suggestions(for: "apple", now: now).isEmpty)
        #expect(h.inlineCompletion(for: "app", now: now) == nil)
        #expect(h.inlineCompletion(for: "xn--pp", now: now) == "le-43d.com")
        // Bookmarks use the same form for their fallback title and matching.
        #expect(History.displayForm("https://xn--mnchen-3ya.de/") == "münchen.de")
        #expect(Bookmarks.siteLabel("https://www.xn--mnchen-3ya.de:8080/a") == "münchen.de:8080")
        #expect(Bookmarks.siteLabel("https://xn--pple-43d.com/") == "xn--pple-43d.com")
        // A pasted xn-- address or a decomposed (NFD) name still finds it.
        #expect(h.suggestions(for: "xn--mnchen", now: now).count == 1)
        #expect(h.suggestions(for: "https://xn--mnchen-3ya.de/stadt", now: now).count == 1)
        #expect(h.suggestions(for: "mu\u{308}nchen", now: now).count == 1)
    }

    @Test func shownNamesOpenTheSameSite() {
        // Cold review: IDNA maps ſ to s, so "ſicher.de" typed back would open
        // sicher.de, another site. Shown only if it reaches the same host.
        let longS = "xn--" + Punycode.encodeLabel("ſicher")!.dropFirst(4) + ".de"
        #expect(HostDisplay.displayHost(longS) == longS)
        for host in ["xn--strae-oqa.de", "xn--mnchen-3ya.de", "xn--espaa-rta.es", "xn--e1afmkfd.xn--p1ai",
                     "xn--wgv71a119e.jp", longS] {
            let shown = HostDisplay.displayHost(host)
            // (The address bar opens typed text as URL(string: "https://" + text).)
            #expect(URL(string: "https://\(shown)/")?.host?.lowercased() == host, "\(shown) opens \(host)")
        }
    }

    @Test func completionNeverStartsInsideACharacter() {
        var h = History()
        let host = Punycode.encodeLabel("हिंदी")! + "." + Punycode.encodeLabel("भारत")!
        h.record(u("https://\(host)/"), title: nil, typed: true, at: now)
        if HostDisplay.displayHost(host) != host {
            #expect(h.inlineCompletion(for: "ह", now: now) == nil) // the rest would start with the vowel sign ि
            #expect(h.inlineCompletion(for: "हिंदी", now: now) == ".भारत")
        }
    }

    @Test func completionNeedsATypedHostAndCantBeWonByVolume() {
        var h = History()
        // A page looping through 2,000 URLs on a lookalike host, never typed.
        for i in 0..<2000 { h.record(u("https://paypa1-secure.test/p\(i)"), title: nil, typed: false, at: now) }
        #expect(h.inlineCompletion(for: "pay", now: now) == nil)
        h.record(u("https://paypal.test/"), title: nil, typed: true, at: daysAgo(20))
        #expect(h.inlineCompletion(for: "pay", now: now) == "pal.test")
        // Even typed once, the lookalike is scored by its best page, not the sum.
        h.record(u("https://paypa1-secure.test/p0"), title: nil, typed: true, at: daysAgo(20))
        h.record(u("https://paypal.test/"), title: nil, typed: true, at: now)
        #expect(h.inlineCompletion(for: "pay", now: now) == "pal.test")
    }

    @Test func aHostCantFloodHistoryWithUntypedPages() {
        var h = History()
        h.record(u("https://flood.test/typed"), title: nil, typed: true, at: daysAgo(1))
        for i in 0..<500 { h.record(u("https://flood.test/p\(i)"), title: nil, typed: false, at: now.addingTimeInterval(Double(i))) }
        let onHost = h.entries.values.filter { $0.host == "flood.test" }
        #expect(onHost.filter { $0.typed == 0 }.count == History.maxUntypedPerHost)
        #expect(h.entries["https://flood.test/typed"] != nil)          // typed pages are never evicted by the cap
        #expect(h.entries["https://flood.test/p499"] != nil && h.entries["https://flood.test/p0"] == nil)
        // Pruning keeps typed pages before untyped ones, even older ones.
        var p = History()
        p.record(u("https://old-typed.test/"), title: nil, typed: true, at: daysAgo(80))
        for i in 0...History.maxEntries { p.record(u("https://n\(i).test/"), title: nil, typed: false, at: now) }
        #expect(p.entries["https://old-typed.test/"] != nil)
    }

    @Test func longURLsAreNotKeptAndTheFileAlwaysFits() throws {
        var h = History()
        let long = u("https://a.test/?q=" + String(repeating: "a", count: History.maxURLLength))
        let stored = h.record(long, title: nil, typed: false, at: now)
        #expect(!stored)
        // Worst case allowed: 10k entries near the URL cap still encode under maxFileBytes.
        for i in 0..<History.maxEntries {
            h.record(u("https://s\(i).test/?q=" + String(repeating: "b", count: History.maxURLLength - 40)),
                     title: String(repeating: "t", count: History.maxTitleLength), typed: false, at: now.addingTimeInterval(Double(i)))
        }
        let data = try h.encodedForFile()
        #expect(data.count <= History.maxFileBytes)
        let back = try #require(History.decode(data, now: now.addingTimeInterval(1e6)))
        #expect(back.count > 0 && back.count < h.count)
        #expect(back.entries["https://s\(History.maxEntries - 1).test/?q=" + String(repeating: "b", count: History.maxURLLength - 40)] != nil)
    }

    @Test func aShorterPeriodPrunesAndDecodesShorter() throws {
        var h = History()
        h.record(u("https://week.test/"), title: nil, typed: true, at: daysAgo(6))
        h.record(u("https://twodays.test/"), title: nil, typed: false, at: daysAgo(1.5))
        h.record(u("https://hour.test/"), title: nil, typed: false, at: now.addingTimeInterval(-3600))
        #expect(h.countVisited(before: History.cutoff(now: now, keepingDays: 1)) == 2)
        #expect(h.countVisited(before: History.cutoff(now: now, keepingDays: 7)) == 0)
        let data = try h.encoded()
        // Decoding honours the period: a typed page isn't spared.
        let oneDay = try #require(History.decode(data, now: now, keepingDays: 1))
        #expect(oneDay.entries.keys.sorted() == ["https://hour.test/"])
        #expect(try #require(History.decode(data, now: now, keepingDays: 7)).count == 3)
        // Nothing to drop: prune says so.
        do { let r = h.prune(now: now, keepingDays: 7); #expect(!r) }
        do { let r = h.prune(now: now, keepingDays: 1); #expect(r) }
        #expect(h.entries.keys.sorted() == ["https://hour.test/"])
    }

    @Test func thePeriodNeverExceedsTheCap() {
        let cap = daysAgo(Double(History.retentionDays))
        #expect(History.cutoff(now: now, keepingDays: 365) == cap)
        #expect(History.cutoff(now: now, keepingDays: 0) == cap, "below one day reads as the cap")
        #expect(History.cutoff(now: now, keepingDays: -3) == cap)
        #expect(History.cutoff(now: now, keepingDays: 14) == daysAgo(14))
        var h = History()
        h.record(u("https://old.test/"), title: nil, typed: false, at: daysAgo(100))
        h.prune(now: now, keepingDays: 365)
        #expect(h.isEmpty)
    }

    @Test func forgettingAndRetention() {
        var h = History()
        h.record(u("https://a.test/"), title: nil, typed: false, at: daysAgo(100))
        h.record(u("https://b.test/"), title: nil, typed: false, at: daysAgo(2))
        h.record(u("https://c.test/"), title: nil, typed: false, at: now.addingTimeInterval(-600))
        h.prune(now: now)
        #expect(h.entries["https://a.test/"] == nil && h.count == 2)
        h.removeVisits(since: now.addingTimeInterval(-3600))
        #expect(h.entries.keys.sorted() == ["https://b.test/"])
        h.remove(url: "https://b.test/")
        #expect(h.isEmpty)
        h.record(u("https://d.test/"), title: nil, typed: false, at: now)
        h.removeAll()
        #expect(h.isEmpty)
    }

    @Test func capKeepsMostRecent() {
        var h = History()
        for i in 0...History.maxEntries {
            h.record(u("https://s\(i).test/"), title: nil, typed: false, at: now.addingTimeInterval(Double(i)))
        }
        #expect(h.count == History.maxEntries * 9 / 10)
        #expect(h.entries["https://s0.test/"] == nil)
        #expect(h.entries["https://s\(History.maxEntries / 10 + 1).test/"] != nil)
        #expect(h.entries["https://s\(History.maxEntries).test/"] != nil)
    }

    /// Runs on the main thread on every keystroke: must stay well under a frame
    /// budget with a full history (debug build; release is several times faster).
    @Test func suggestionsAreFastWithFullHistory() {
        var h = History()
        for i in 0..<History.maxEntries {
            h.record(u("https://site\(i % 900).test/page/\(i)?q=\(i)"), title: "Page number \(i) about topic \(i % 37)",
                     typed: i % 5 == 0, at: now.addingTimeInterval(-Double(i) * 60))
        }
        let clock = ContinuousClock()
        var results = 0
        // Best of 3 (other tests run in parallel and steal the CPU).
        let elapsed = (0..<3).map { _ in
            clock.measure {
                for q in ["s", "si", "sit", "site1", "site12", "topic 3"] {
                    results += h.suggestions(for: q, now: now).count
                    _ = h.inlineCompletion(for: q, now: now)
                }
            }
        }.min()!
        let perKey = elapsed / 6
        print("history: 10k entries, per keystroke \(perKey)")
        #expect(results > 0)
        #expect(perKey < .milliseconds(50))
    }

    @Test func recentIsNewestFirst() {
        var h = History()
        h.record(u("https://a.test/"), title: nil, typed: false, at: daysAgo(1))
        h.record(u("https://b.test/"), title: nil, typed: false, at: now)
        #expect(h.recent(limit: 5).map(\.url) == ["https://b.test/", "https://a.test/"])
        #expect(h.recent(limit: 1).count == 1)
    }

    @Test func fileRoundTripRevalidatesEntries() throws {
        var h = History()
        h.record(u("https://a.test/p"), title: "A", typed: true, at: daysAgo(1))
        let data = try h.encoded()
        #expect(History.decode(data, now: now) == h)
        // An edited file: secrets, bad schemes, impossible counts and future dates are cleaned.
        let edited = """
        {"version":1,"entries":[
          {"url":"https://a.test/cb?token=x","title":"T\\nX","visits":3,"typed":9,"lastVisit":\(now.timeIntervalSinceReferenceDate + 999_999)},
          {"url":"file:///etc/passwd","visits":1,"typed":0,"lastVisit":0},
          {"url":"https://zero.test/","visits":0,"typed":0,"lastVisit":0}]}
        """
        let d = try #require(History.decode(Data(edited.utf8), now: now))
        #expect(d.entries.keys.sorted() == ["https://a.test/cb"])
        let e = d.entries["https://a.test/cb"]
        #expect(e?.typed == 3 && e?.title == "T X" && e?.lastVisit == now)
        #expect(History.decode(Data("{\"version\":2,\"entries\":[]}".utf8), now: now) == nil)
        #expect(History.decode(Data("garbage".utf8), now: now) == nil)
    }

    @Test func privateFileIsOwnerOnly() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zs-hist-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let f = dir.appendingPathComponent("history.json")
        try PrivateFile.write(Data("{}".utf8), to: f)
        let perms = try FileManager.default.attributesOfItem(atPath: f.path)[.posixPermissions] as? Int
        #expect(perms == 0o600)
        #expect(PrivateFile.read(f, maxBytes: 10) == Data("{}".utf8))
        #expect(PrivateFile.read(f, maxBytes: 1) == nil)
        #expect(PrivateFile.read(dir.appendingPathComponent("missing"), maxBytes: 10) == nil)
    }
}
