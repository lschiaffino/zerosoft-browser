import Foundation
import Testing
@testable import BrowserCore

@Suite struct UserNavigationMarkTests {
    let back = URL(string: "https://shop.test/cart")!
    let elsewhere = URL(string: "https://a2.evil/")!

    @Test func backStandsForBackForwardAndResendsOnly() {
        let m = UserNavigationMark(kind: .history, at: 100, target: back)
        #expect(m.matches(.backForward, now: 100.5))
        #expect(m.matches(.formResubmitted, now: 100.5), "Back to a form result")
        #expect(!m.matches(.reload, now: 100.5), "a Back doesn't vouch for a reload")
        #expect(!m.matches(.other, now: 100.5))
    }

    @Test func backVouchesForANewSiteOnlyAtItsOwnEntry() {
        let m = UserNavigationMark(kind: .history, at: 100, target: back)
        #expect(m.isFor(back))
        // Back onto a pushState entry never reached the policy; the page's
        // popstate handler then calls history.go(-2) to another entry.
        #expect(!m.isFor(elsewhere))
        #expect(!m.isFor(URL(string: "https://shop.test/other")!))
        #expect(!m.isFor(nil))
        #expect(!UserNavigationMark(kind: .history, at: 100).isFor(back), "no entry: vouches for nothing")
        #expect(!UserNavigationMark(kind: .reload, at: 100, target: back).isFor(back), "a reload vouches for no entry")
    }

    @Test func entriesOfOneDocumentMatch() {
        // WebKit's Forward into a document with pushState entries can ask
        // for another of its #fragment entries than the list's forward item.
        let m = UserNavigationMark(kind: .history, at: 100, target: URL(string: "http://[::1]:8835/index.html")!)
        #expect(m.isFor(URL(string: "http://[::1]:8835/index.html#trap")!))
        let f = UserNavigationMark(kind: .history, at: 100, target: URL(string: "https://shop.test/a?q=1#x")!)
        #expect(f.isFor(URL(string: "https://shop.test/a?q=1")!))
        #expect(!f.isFor(URL(string: "https://shop.test/a?q=2#x")!), "another query is another document")
        #expect(!m.isFor(URL(string: "http://[::1]:8835/other.html#trap")!))
        #expect(!m.isFor(URL(string: "http://localhost:8835/index.html")!))
    }

    @Test func reloadMatchesReloadsOnly() {
        let m = UserNavigationMark(kind: .reload, at: 100)
        #expect(m.matches(.reload, now: 101))
        #expect(m.matches(.formResubmitted, now: 101))
        #expect(!m.matches(.backForward, now: 101))
    }

    @Test func markExpires() {
        let m = UserNavigationMark(kind: .history, at: 100, target: back)
        #expect(m.matches(.backForward, now: 100 + UserNavigationMark.lifetime - 0.01))
        #expect(!m.matches(.backForward, now: 100 + UserNavigationMark.lifetime))
        #expect(!m.matches(.backForward, now: 99), "a clock going backwards doesn't help")
    }
}
