import Foundation
import Testing
@testable import BrowserCore

@Suite struct HistoryListTests {
    var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Argentina/Buenos_Aires")!
        return c
    }()
    // Thursday, December 31, 2026, 15:00 in Buenos Aires (UTC−3).
    let now = Date(timeIntervalSince1970: 1_798_740_000)

    func u(_ s: String) -> URL { URL(string: s)! }

    func sample() -> History {
        var h = History()
        h.record(u("https://news.example/today"), title: "Morning news", typed: false, at: now.addingTimeInterval(-3_600))
        h.record(u("https://docs.example/swift"), title: "Swift docs", typed: true, at: now.addingTimeInterval(-60))
        h.record(u("https://shop.example/cart"), title: "Cart", typed: false, at: now.addingTimeInterval(-86_400))
        h.record(u("https://www.weather.example/"), title: "Weather", typed: false, at: now.addingTimeInterval(-3 * 86_400))
        return h
    }

    @Test func newestFirstGroupedByDay() {
        let days = HistoryList.days(sample(), calendar: cal)
        #expect(days.count == 3)
        #expect(days.map { $0.entries.map(\.title) } == [["Swift docs", "Morning news"], ["Cart"], ["Weather"]])
        #expect(days.map(\.start) == days.map { cal.startOfDay(for: $0.entries[0].lastVisit) })
        #expect(days[0].start > days[1].start && days[1].start > days[2].start)
    }

    @Test func searchMatchesTitleOrAddressLikeTheAddressBar() {
        #expect(HistoryList.days(sample(), query: "swift", calendar: cal).flatMap(\.entries).map(\.title) == ["Swift docs"])
        #expect(HistoryList.days(sample(), query: "SHOP.example", calendar: cal).flatMap(\.entries).map(\.title) == ["Cart"])
        // Scheme and www. are ignored, as in the address bar.
        #expect(HistoryList.days(sample(), query: "https://www.weather", calendar: cal).flatMap(\.entries).map(\.title) == ["Weather"])
        // Every term must match.
        #expect(HistoryList.days(sample(), query: "news morning", calendar: cal).flatMap(\.entries).count == 1)
        #expect(HistoryList.days(sample(), query: "news cart", calendar: cal).isEmpty)
        #expect(HistoryList.days(sample(), query: "   ", calendar: cal).flatMap(\.entries).count == 4)
    }

    @Test func emptyHistoryHasNoDays() {
        #expect(HistoryList.days(History(), calendar: cal).isEmpty)
    }

    @Test func dayTitles() {
        let today = cal.startOfDay(for: now)
        let en = Locale(identifier: "en_US")
        #expect(HistoryList.title(of: today, now: now, calendar: cal, locale: en) == "Today")
        #expect(HistoryList.title(of: today.addingTimeInterval(-86_400), now: now, calendar: cal, locale: en) == "Yesterday")
        #expect(HistoryList.title(of: today.addingTimeInterval(-3 * 86_400), now: now, calendar: cal, locale: en) == "Monday, December 28, 2026")
    }

    @Test func counts() {
        #expect(HistoryList.countText(0) == "0 pages")
        #expect(HistoryList.countText(1) == "1 page")
        #expect(HistoryList.countText(12) == "12 pages")
    }

    @Test func voiceOverHearsTheSearchCount() {
        #expect(HistoryList.announcement(count: 3, query: "swift") == "3 pages")
        #expect(HistoryList.announcement(count: 1, query: "swift") == "1 page")
        #expect(HistoryList.announcement(count: 0, query: "zzz") == "No Results")
        #expect(HistoryList.announcement(count: 40, query: "") == nil)
        #expect(HistoryList.announcement(count: 40, query: "   ") == nil)
        #expect(HistoryList.announcement(count: 0, query: "swift", enabled: false) == nil)
    }

    @Test func plainOpenIsInFront() {
        #expect(HistoryOpen.disposition(command: false, shift: false) == .newTabs(foreground: true))
        // ⇧ alone is still a plain open; the setting is about ⌘ only.
        #expect(HistoryOpen.disposition(command: false, shift: true) == .newTabs(foreground: true))
        #expect(HistoryOpen.disposition(command: false, shift: false, switchToNewTabs: true) == .newTabs(foreground: true))
    }

    @Test func commandOpensBehindAndShiftSwaps() {
        #expect(HistoryOpen.disposition(command: true, shift: false) == .newTabs(foreground: false))
        #expect(HistoryOpen.disposition(command: true, shift: true) == .newTabs(foreground: true))
    }

    @Test func switchToNewTabsSwapsCommandLikeLinks() {
        #expect(HistoryOpen.disposition(command: true, shift: false, switchToNewTabs: true) == .newTabs(foreground: true))
        #expect(HistoryOpen.disposition(command: true, shift: true, switchToNewTabs: true) == .newTabs(foreground: false))
        // Same answer as a ⌘-clicked link for every combination.
        for cmdShift in [false, true] {
            for setting in [false, true] {
                let link = LinkClick.disposition(command: true, shift: cmdShift, control: false, button: 1, switchToNewTabs: setting)
                #expect(link == .newTab(foreground: HistoryOpen.disposition(command: true, shift: cmdShift, switchToNewTabs: setting) == .newTabs(foreground: true)))
            }
        }
    }

    @Test func backgroundTabsGoAfterTheCurrentOneInOrder() {
        #expect(HistoryOpen.backgroundIndex(previous: nil, current: 1, count: 4) == 2)
        #expect(HistoryOpen.backgroundIndex(previous: 2, current: 1, count: 5) == 3)
        #expect(HistoryOpen.backgroundIndex(previous: nil, current: 3, count: 4) == 4)
        // The first landed past a pinned block (current pinned at 0, block of 3):
        // the next follows it, not the current tab.
        #expect(HistoryOpen.backgroundIndex(previous: 3, current: 0, count: 5) == 4)
        // Simulated batch through the pinned rule keeps list order.
        var pinned = [true, true, true, false]
        var order: [Int] = []
        var prev: Int?
        for n in 0..<3 {
            let at = TabPinning.insertionIndex(requested: HistoryOpen.backgroundIndex(previous: prev, current: 0, count: pinned.count),
                                               isPinned: false, pinned: pinned)
            pinned.insert(false, at: at)
            order.insert(n, at: at - 3 >= 0 ? at - 3 : 0)
            prev = at
        }
        #expect(order.prefix(3) == [0, 1, 2])
        // No current tab (or a stale index): at the end.
        #expect(HistoryOpen.backgroundIndex(previous: nil, current: nil, count: 4) == 4)
        #expect(HistoryOpen.backgroundIndex(previous: nil, current: 9, count: 4) == 4)
        #expect(HistoryOpen.backgroundIndex(previous: nil, current: -1, count: 0) == 0)
    }
}
