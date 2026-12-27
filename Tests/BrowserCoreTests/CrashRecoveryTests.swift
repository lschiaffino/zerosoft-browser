import Foundation
import Testing
@testable import BrowserCore

@Suite struct CrashRecoveryTests {
    let t0 = Date(timeIntervalSince1970: 1_000_000)

    @Test func frontTabReloadsOnceThenStops() {
        var c = CrashRecovery()
        #expect(c.crashed(at: t0, isFrontTab: true, isPostResult: false) == .reload)
        #expect(c.crashed(at: t0.addingTimeInterval(5), isFrontTab: true, isPostResult: false) == .showPanel(.repeated))
        #expect(c.crashed(at: t0.addingTimeInterval(6), isFrontTab: true, isPostResult: false) == .showPanel(.repeated))
    }

    @Test func aCrashLongAfterTheLastOneReloadsAgainButNotForever() {
        var c = CrashRecovery()
        _ = c.crashed(at: t0, isFrontTab: true, isPostResult: false)
        #expect(c.crashed(at: t0.addingTimeInterval(CrashRecovery.window + 1), isFrontTab: true, isPostResult: false) == .reload)
        #expect(c.recent.count == 1)
        // A page that dies a minute after every load: the third time, stop.
        #expect(c.crashed(at: t0.addingTimeInterval(2 * CrashRecovery.window + 2), isFrontTab: true, isPostResult: false) == .showPanel(.repeated))
        c.reset()
        #expect(c.crashed(at: t0.addingTimeInterval(2 * CrashRecovery.window + 3), isFrontTab: true, isPostResult: false) == .reload)
    }

    @Test func backgroundTabsSleepInsteadOfReloading() {
        var c = CrashRecovery()
        #expect(c.crashed(at: t0, isFrontTab: false, isPostResult: false) == .sleep)
        // Crashing again right after (it woke up and crashed on load): stop.
        #expect(c.crashed(at: t0.addingTimeInterval(3), isFrontTab: true, isPostResult: false) == .showPanel(.repeated))
    }

    @Test func formResultsAreNeverResentByThemselves() {
        var c = CrashRecovery()
        #expect(c.crashed(at: t0, isFrontTab: true, isPostResult: true) == .showPanel(.postResult))
        var b = CrashRecovery()
        #expect(b.crashed(at: t0, isFrontTab: false, isPostResult: true) == .showPanel(.postResult))
    }

    @Test func panelTextNamesTheSite() {
        #expect(CrashRecovery.title(.repeated) == "This page keeps crashing")
        #expect(CrashRecovery.detail(.repeated, host: "maps.test").hasPrefix("maps.test stopped working again"))
        #expect(CrashRecovery.detail(.postResult, host: "").contains("send the form again"))
    }
}
