import Foundation
import Testing
@testable import BrowserCore

@Suite struct AutoplayTests {
    private let page = URL(string: "https://videos.example/watch?v=1")!

    @Test func defaultStopsMediaWithSound() {
        let a = AutoplayExceptions()
        #expect(AutoplayPolicy.default == .stopWithSound)
        #expect(a.policy(forPage: page) == .stopWithSound)
        #expect(!a.hasChoice(forPage: page))
    }

    @Test func webKitValuesNeverFallBackToDefault() {
        // 0 would mean "use the configuration", which a per-site choice must never do.
        #expect(AutoplayPolicy.allowAll.webKitValue == 1)
        #expect(AutoplayPolicy.stopWithSound.webKitValue == 2)
        #expect(AutoplayPolicy.never.webKitValue == 3)
        #expect(Set(AutoplayPolicy.allCases.map(\.webKitValue)).count == 3)
    }

    @Test func titlesMatchSafari() {
        #expect(AutoplayPolicy.allCases.map(\.title) == ["Allow All Auto-Play", "Stop Media with Sound", "Never Auto-Play"])
    }

    @Test func choiceIsPerSiteAndPort() {
        var a = AutoplayExceptions()
        let changed = a.set(.allowAll, forPage: page)
        #expect(changed)
        #expect(a.policy(forPage: URL(string: "http://videos.example/other")!) == .allowAll)
        #expect(a.policy(forPage: URL(string: "https://VIDEOS.example./x")!) == .allowAll)
        #expect(a.policy(forPage: URL(string: "https://videos.example:8443/")!) == .stopWithSound)
        #expect(a.policy(forPage: URL(string: "https://sub.videos.example/")!) == .stopWithSound)
        #expect(a.policy(forPage: URL(string: "https://ads.example/")!) == .stopWithSound)
    }

    @Test func noSiteNoChoice() {
        var a = AutoplayExceptions()
        for s in ["file:///Users/x/page.html", "about:blank", "data:text/html,hi"] {
            let u = URL(string: s)!
            let changed = a.set(.allowAll, forPage: u)
            #expect(!changed)
            #expect(a.policy(forPage: u) == .stopWithSound)
        }
        let none = a.set(.never, forPage: nil)
        #expect(!none)
        #expect(a.sites.isEmpty)
    }

    @Test func settingTheDefaultForgetsTheSite() {
        var a = AutoplayExceptions()
        a.set(.never, forPage: page)
        #expect(a.hasChoice(forPage: page))
        a.set(.stopWithSound, forPage: page)
        #expect(!a.hasChoice(forPage: page))
        #expect(a.sites.isEmpty)
    }

    @Test func capForgetsTheOldest() {
        var a = AutoplayExceptions()
        for i in 0..<(AutoplayExceptions.maxSites + 3) {
            a.set(.never, forPage: URL(string: "https://s\(i).example/")!)
        }
        #expect(a.sites.count == AutoplayExceptions.maxSites)
        #expect(a.policy(forPage: URL(string: "https://s0.example/")!) == .stopWithSound)
        #expect(a.policy(forPage: URL(string: "https://s3.example/")!) == .never)
        // Setting an old site again makes it the newest.
        a.set(.allowAll, forPage: URL(string: "https://s3.example/")!)
        a.set(.never, forPage: URL(string: "https://late.example/")!)
        #expect(a.policy(forPage: URL(string: "https://s3.example/")!) == .allowAll)
        #expect(a.policy(forPage: URL(string: "https://s4.example/")!) == .stopWithSound)
    }

    @Test func sitesWithoutAChoiceFollowTheSettingsDefault() {
        var a = AutoplayExceptions()
        a.set(.allowAll, forPage: page, fallback: .never)
        let other = URL(string: "https://news.example/")!
        #expect(a.policy(forPage: other, fallback: .never) == .never)
        #expect(a.policy(forPage: page, fallback: .never) == .allowAll)
        #expect(a.policy(forPage: URL(string: "file:///tmp/a.html")!, fallback: .allowAll) == .allowAll)
    }

    @Test func choosingStopWithSoundUnderANeverDefaultIsKept() {
        // With Never for other sites, Stop Media with Sound is a real choice.
        var a = AutoplayExceptions()
        a.set(.stopWithSound, forPage: page, fallback: .never)
        #expect(a.hasChoice(forPage: page))
        #expect(a.policy(forPage: page, fallback: .never) == .stopWithSound)
        // Choosing what other sites get forgets the site again.
        a.set(.never, forPage: page, fallback: .never)
        #expect(!a.hasChoice(forPage: page))
    }

    @Test func settingsDefaultIsStoredAndValidated() throws {
        let name = "autoplay-test-\(UUID().uuidString)"
        let d = try #require(UserDefaults(suiteName: name))
        defer { d.removePersistentDomain(forName: name) }
        #expect(BrowserSettings.autoplayDefault(in: d) == .stopWithSound)
        BrowserSettings.setAutoplayDefault(.never, in: d)
        #expect(BrowserSettings.autoplayDefault(in: d) == .never)
        d.set(42, forKey: BrowserSettings.autoplayDefaultKey)
        #expect(BrowserSettings.autoplayDefault(in: d) == .stopWithSound)
        d.set("allowAll", forKey: BrowserSettings.autoplayDefaultKey)
        #expect(BrowserSettings.autoplayDefault(in: d) == .stopWithSound)
        d.set(true, forKey: BrowserSettings.autoplayDefaultKey) // YES bridges to 1 (Allow All)
        #expect(BrowserSettings.autoplayDefault(in: d) == .stopWithSound)
        d.set(0.5, forKey: BrowserSettings.autoplayDefaultKey)
        #expect(BrowserSettings.autoplayDefault(in: d) == .stopWithSound)
        d.set(2, forKey: BrowserSettings.autoplayDefaultKey)
        #expect(BrowserSettings.autoplayDefault(in: d) == .never)
    }

    @Test func aSiteChoiceOutlivesLaterChangesOfTheDefault() {
        var a = AutoplayExceptions()
        // Default Never; the site gets Stop Media with Sound of its own.
        a.set(.stopWithSound, forPage: page, fallback: .never)
        // The default goes back to Stop Media with Sound: the site keeps its entry…
        #expect(a.hasChoice(forPage: page))
        #expect(a.policy(forPage: page, fallback: .stopWithSound) == .stopWithSound)
        // …so a later Allow All default doesn't carry it along.
        #expect(a.policy(forPage: page, fallback: .allowAll) == .stopWithSound)
        #expect(a.policy(forPage: URL(string: "https://news.example/")!, fallback: .allowAll) == .allowAll)
    }

    @Test func privateWindowCopiesAndStaysApart() {
        var s = SiteExceptions()
        s.autoplay.set(.allowAll, forPage: page)
        var p = s.forPrivateWindow()
        #expect(p.autoplay.policy(forPage: page) == .allowAll)
        p.autoplay.set(.never, forPage: URL(string: "https://secret.example/")!)
        #expect(s.autoplay.policy(forPage: URL(string: "https://secret.example/")!) == .stopWithSound)
    }
}
