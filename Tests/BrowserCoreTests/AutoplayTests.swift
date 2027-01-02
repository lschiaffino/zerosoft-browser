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

    @Test func noticeStartsEmpty() {
        let n = AutoplayNotice()
        #expect(!n.stopped && !n.stoppedWithSound)
    }

    @Test func noticeRecordsOnlyPreventedMedia() {
        var n = AutoplayNotice()
        // 1 = played after being prevented, 2 = autoplayed past the threshold,
        // 3 = the user interfered with playback: none is a stop.
        for e in [1, 2, 3, 99, -1] {
            let changed = n.handle(event: e, flags: AutoplayNotice.hasAudioFlag)
            #expect(!changed)
        }
        #expect(!n.stopped)
        let silent = n.handle(event: AutoplayNotice.didPreventEvent, flags: 0)
        #expect(silent && n.stopped && !n.stoppedWithSound)
        #expect(n.label == "Auto-Play stopped media on this page.")
        #expect(n.summary == "Auto-Play stopped media on this page. Click to change Auto-Play for this site.")
        let again = n.handle(event: 0, flags: 1 << 1)
        #expect(!again) // nothing new to show
        let sound = n.handle(event: 0, flags: AutoplayNotice.hasAudioFlag | 1 << 2)
        #expect(sound && n.stoppedWithSound)
        #expect(n.summary == "Auto-Play stopped media with sound on this page. Click to change Auto-Play for this site.")
        // A later silent stop doesn't take back "with sound".
        n.handle(event: 0, flags: 0)
        #expect(n.stoppedWithSound)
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
