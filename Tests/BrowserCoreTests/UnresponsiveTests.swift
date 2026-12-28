import Foundation
import Testing
@testable import BrowserCore

@Suite struct UnresponsiveTests {
    @Test func barShowsWhileHungAndGoesWhenThePageAnswers() {
        var u = UnresponsiveState()
        #expect(!u.showsBar(now: 0))
        u.becameUnresponsive(now: 5)
        #expect(u.isUnresponsive && u.showsBar(now: 5))
        u.becameUnresponsive(now: 9) // repeated report keeps the first time
        #expect(u.since == 5)
        u.becameResponsive()
        #expect(!u.isUnresponsive && !u.showsBar(now: 10))
    }

    @Test func waitHidesTheBarThenItComesBackIfStillHung() {
        var u = UnresponsiveState()
        u.becameUnresponsive(now: 0)
        u.wait(now: 1)
        #expect(!u.showsBar(now: 1))
        #expect(u.nextCheck(now: 1) == 1 + UnresponsiveState.waitInterval)
        #expect(!u.showsBar(now: UnresponsiveState.waitInterval))
        #expect(u.showsBar(now: 1 + UnresponsiveState.waitInterval))
        #expect(u.nextCheck(now: 1 + UnresponsiveState.waitInterval) == nil)
    }

    @Test func answeringDuringAWaitClearsIt() {
        var u = UnresponsiveState()
        u.becameUnresponsive(now: 0)
        u.wait(now: 1)
        u.becameResponsive()
        #expect(u.nextCheck(now: 2) == nil)
        // A new hang later shows the bar at once, not after the old wait.
        u.becameUnresponsive(now: 3)
        #expect(u.showsBar(now: 3))
    }

    @Test func waitOnAResponsivePageDoesNothing() {
        var u = UnresponsiveState()
        u.wait(now: 0)
        #expect(u.hiddenUntil == nil && !u.showsBar(now: 0))
    }

    @Test func textNamesTheSiteAndTabsThatStopToo() {
        #expect(UnresponsiveText.title(host: "scam.test") == "scam.test isn\u{2019}t responding")
        #expect(UnresponsiveText.title(host: "") == "This page isn\u{2019}t responding")
        #expect(!UnresponsiveText.detail(otherTabHosts: []).contains("also stops"))
        #expect(UnresponsiveText.detail(otherTabHosts: ["scam.test"]).hasSuffix("also stops 1 other tab: scam.test."))
        // A popup on another site shares its opener's process: named, not "this site".
        #expect(UnresponsiveText.detail(otherTabHosts: ["Mail.Example", "mail.example", "bank.test"])
            .hasSuffix("also stops 3 other tabs: mail.example, bank.test."))
        #expect(UnresponsiveText.detail(otherTabHosts: [""]).hasSuffix("also stops 1 other tab."))
        #expect(UnresponsiveText.detail(otherTabHosts: ["a.test", "b.test", "c.test", "d.test", "e.test"])
            .hasSuffix("also stops 5 other tabs: a.test, b.test, c.test and 2 more."))
    }

    @Test func showAgainEndsAWait() {
        var u = UnresponsiveState()
        u.becameUnresponsive(now: 0)
        u.wait(now: 0)
        #expect(!u.showsBar(now: 1))
        u.showAgain()
        #expect(u.showsBar(now: 1))
    }

    @Test func aStoppedPageGetsItsOwnPanelText() {
        #expect(CrashRecovery.title(.stopped) == "You stopped this page")
        #expect(CrashRecovery.detail(.stopped, host: "scam.test").hasPrefix("scam.test wasn\u{2019}t responding"))
    }

    @Test func probeRaisesTheBarAndOnlyItsAnswerClearsIt() {
        var u = UnresponsiveState()
        u.probeTimedOut(now: 3)
        #expect(u.isUnresponsive && u.fromProbe && u.showsBar(now: 3))
        u.probeAnswered()
        #expect(!u.isUnresponsive && !u.fromProbe)
        // WebKit's report takes over: a late probe answer doesn't hide its bar.
        u.probeTimedOut(now: 10)
        u.becameUnresponsive(now: 11)
        #expect(!u.fromProbe && u.since == 10)
        u.probeAnswered()
        #expect(u.isUnresponsive)
        // A probe never overrides a hang WebKit already reported.
        var w = UnresponsiveState()
        w.becameUnresponsive(now: 1)
        w.probeTimedOut(now: 4)
        #expect(!w.fromProbe && w.since == 1)
        w.probeAnswered()
        #expect(w.isUnresponsive)
        // An answer with nothing pending changes nothing; Wait works the same.
        var x = UnresponsiveState()
        x.probeAnswered()
        #expect(x == UnresponsiveState())
        x.probeTimedOut(now: 0)
        x.wait(now: 1)
        #expect(!x.showsBar(now: 2) && x.showsBar(now: 1 + UnresponsiveState.waitInterval))
        x.becameResponsive()
        #expect(!x.fromProbe)
    }
}
