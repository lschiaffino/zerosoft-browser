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
}
