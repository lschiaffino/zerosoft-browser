import Foundation
import Testing
@testable import BrowserCore

@Suite struct BookmarksBarTests {
    @Test func everythingFitsWithoutAChevron() {
        #expect(BookmarksBarLayout.fitCount(widths: [50, 50, 50], available: 160, spacing: 4, chevron: 30) == 3)
        #expect(BookmarksBarLayout.fitCount(widths: [], available: 100, spacing: 4, chevron: 30) == 0)
    }

    @Test func leftoversMakeRoomForTheChevron() {
        // 3 × 50 + 2 × 4 = 158 fits alone, but a 4th item needs the chevron.
        #expect(BookmarksBarLayout.fitCount(widths: [50, 50, 50, 50], available: 160, spacing: 4, chevron: 30) == 2)
        // The last item doesn't need the chevron after it.
        #expect(BookmarksBarLayout.fitCount(widths: [50, 50], available: 104, spacing: 4, chevron: 30) == 2)
        // One short of both: the first and the chevron (50 + 4 + 30).
        #expect(BookmarksBarLayout.fitCount(widths: [50, 50], available: 103, spacing: 4, chevron: 30) == 1)
        #expect(BookmarksBarLayout.fitCount(widths: [50, 50], available: 83, spacing: 4, chevron: 30) == 0)
        // Nothing fits: all in the menu.
        #expect(BookmarksBarLayout.fitCount(widths: [200, 10], available: 100, spacing: 4, chevron: 30) == 0)
    }

    @Test func totalCountsItemsWithoutWidths() {
        // Two widths given, 10,000 items in all: the chevron is still needed.
        #expect(BookmarksBarLayout.fitCount(widths: [50, 50], total: 10_000, available: 104, spacing: 4, chevron: 30) == 1)
        #expect(BookmarksBarLayout.fitCount(widths: [50, 50], total: 2, available: 104, spacing: 4, chevron: 30) == 2)
    }

    @Test func neverMoreThanTheCap() {
        let many = Array(repeating: 10.0, count: 200)
        let n = BookmarksBarLayout.fitCount(widths: many, available: 1_000_000, spacing: 0, chevron: 10)
        #expect(n == BookmarksBarLayout.maxButtons)
    }

    @Test func titlesAndHelpShowTheRealSite() {
        let b = Bookmark(url: "https://paypa1.example/login", title: "PayPal", added: Date())
        #expect(BookmarksBarLayout.title(b) == "PayPal")
        #expect(BookmarksBarLayout.help(b) == "paypa1.example: \u{201C}PayPal\u{201D}\nhttps://paypa1.example/login")
        // A title that names another site comes after the real one.
        let fake = Bookmark(url: "https://paypa1.example/", title: "PayPal \u{2014} paypal.com", added: Date())
        #expect(BookmarksBarLayout.help(fake).hasPrefix("paypa1.example: "))
        let long = Bookmark(url: "https://a.example/", title: String(repeating: "x", count: 40), added: Date())
        #expect(BookmarksBarLayout.title(long).count == BookmarksBarLayout.titleLimit)
        #expect(BookmarksBarLayout.title(long).hasSuffix("…"))
        let blank = Bookmark(url: "https://www.blank.example/", title: "  ", added: Date())
        #expect(BookmarksBarLayout.title(blank) == "blank.example")
        #expect(BookmarksBarLayout.help(blank) == "blank.example\nhttps://www.blank.example/")
    }
}
