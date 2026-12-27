import Foundation
import Testing
@testable import BrowserCore

@Suite struct SuspensionPolicyTests {
    let now = Date(timeIntervalSince1970: 1_000_000)
    func ago(_ minutes: Double) -> Date { now.addingTimeInterval(-minutes * 60) }

    @Test func timerSuspendsOnlyTabsIdlePastTimeout() {
        let tabs = [
            TabActivity(id: 1, isCurrent: true, lastActive: ago(60)),
            TabActivity(id: 2, lastActive: ago(11)),
            TabActivity(id: 3, lastActive: ago(9)),
            TabActivity(id: 4, lastActive: ago(30)),
        ]
        #expect(SuspensionPolicy.default.tabsToSuspend(tabs, now: now, trigger: .timer) == [4, 2])
    }

    @Test func neverSuspendsCurrentLoadingMediaPinnedOrAlreadySuspended() {
        let old = ago(120)
        let tabs = [
            TabActivity(id: 1, isCurrent: true, lastActive: old),
            TabActivity(id: 2, isLoading: true, lastActive: old),
            TabActivity(id: 3, isPlayingMedia: true, lastActive: old),
            TabActivity(id: 4, isPinned: true, lastActive: old),
            TabActivity(id: 5, isSuspended: true, lastActive: old),
            TabActivity(id: 6, isPostResult: true, lastActive: old),
        ]
        for trigger in [SuspensionPolicy.Trigger.timer, .memoryPressure] {
            #expect(SuspensionPolicy.default.tabsToSuspend(tabs, now: now, trigger: trigger).isEmpty)
        }
    }

    @Test func memoryPressureSuspendsEveryEligibleBackgroundTab() {
        let tabs = [
            TabActivity(id: 1, isCurrent: true, lastActive: now),
            TabActivity(id: 2, lastActive: ago(0.5)),
            TabActivity(id: 3, lastActive: ago(2)),
        ]
        #expect(SuspensionPolicy.default.tabsToSuspend(tabs, now: now, trigger: .memoryPressure) == [3, 2])
    }

    @Test func keepAliveProtectsMostRecentBackgroundTabs() {
        let p = SuspensionPolicy(idleTimeout: 60, keepAliveCount: 1)
        let tabs = [
            TabActivity(id: 1, isCurrent: true, lastActive: now),
            TabActivity(id: 2, lastActive: ago(5)),
            TabActivity(id: 3, lastActive: ago(50)),
        ]
        #expect(p.tabsToSuspend(tabs, now: now, trigger: .memoryPressure) == [3])
    }

    @Test func nilTimeoutDisablesTimerButNotMemoryPressure() {
        let p = SuspensionPolicy(idleTimeout: nil)
        let tabs = [TabActivity(id: 1, isCurrent: true, lastActive: now), TabActivity(id: 2, lastActive: ago(600))]
        #expect(p.tabsToSuspend(tabs, now: now, trigger: .timer).isEmpty)
        #expect(p.tabsToSuspend(tabs, now: now, trigger: .memoryPressure) == [2])
    }

    @Test func negativeKeepAliveIsClamped() {
        #expect(SuspensionPolicy(keepAliveCount: -3).keepAliveCount == 0)
    }
}
