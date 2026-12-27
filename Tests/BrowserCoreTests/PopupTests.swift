import Foundation
import Testing
@testable import BrowserCore

@Suite struct PopupGateTests {
    @Test func noGestureIsBlocked() {
        var gate = PopupGate(), burst = PopupBurst()
        #expect(gate.decide(userInitiated: false, siteAllowed: false, now: 100, burst: &burst) == .block)
        #expect(gate.decide(userInitiated: false, siteAllowed: false, now: 500, burst: &burst) == .block)
    }

    @Test func oneClickOpensOnePopup() {
        var gate = PopupGate(), burst = PopupBurst()
        #expect(gate.decide(userInitiated: true, siteAllowed: false, now: 100, burst: &burst) == .allow(foreground: true))
        // The same click handler calling window.open again.
        #expect(gate.decide(userInitiated: true, siteAllowed: false, now: 100.2, burst: &burst) == .block)
        #expect(gate.decide(userInitiated: true, siteAllowed: false, now: 100.9, burst: &burst) == .block)
        // A later click.
        #expect(gate.decide(userInitiated: true, siteAllowed: false, now: 101.1, burst: &burst) == .allow(foreground: true))
    }

    @Test func allowedSiteOpensInTheBackgroundWithoutAGesture() {
        var gate = PopupGate(), burst = PopupBurst()
        #expect(gate.decide(userInitiated: false, siteAllowed: true, now: 100, burst: &burst) == .allow(foreground: false))
        // A second popup from the same click on an allowed site: background.
        #expect(gate.decide(userInitiated: true, siteAllowed: true, now: 101, burst: &burst) == .allow(foreground: true))
        #expect(gate.decide(userInitiated: true, siteAllowed: true, now: 101.1, burst: &burst) == .allow(foreground: false))
    }

    @Test func tabBombStopsAtTheBurstLimitEvenWhenAllowed() {
        var gate = PopupGate(), burst = PopupBurst()
        var opened = 0
        for i in 0..<100 where gate.decide(userInitiated: false, siteAllowed: true, now: 100 + Double(i) * 0.01, burst: &burst) != .block { opened += 1 }
        #expect(opened == PopupBurst.limit)
        // A click in the burst is refused too, then the window slides.
        #expect(gate.decide(userInitiated: true, siteAllowed: true, now: 101, burst: &burst) == .block)
        #expect(gate.decide(userInitiated: true, siteAllowed: true, now: 100 + PopupBurst.window + 1, burst: &burst) == .allow(foreground: true))
    }

    /// Popups opening popups: every new tab has a fresh gate, but the
    /// window's budget is shared, so the chain can't multiply.
    @Test func popupChainsShareTheWindowBudget() {
        var burst = PopupBurst()
        var gates = [PopupGate()]
        var opened = 0
        var t = 100.0
        while !gates.isEmpty, opened < 1000 {
            var g = gates.removeFirst()
            for _ in 0..<10 {
                t += 0.001
                if g.decide(userInitiated: false, siteAllowed: true, now: t, burst: &burst) != .block {
                    opened += 1
                    gates.append(PopupGate())
                }
            }
        }
        #expect(opened == PopupBurst.limit)
    }

    /// One click, each new about:blank popup opening the next from the same
    /// handler: every tab has a fresh gate, the click budget is the window's.
    @Test func oneClickCantChainThroughNewPopups() {
        var burst = PopupBurst()
        var opener = PopupGate()
        #expect(opener.decide(userInitiated: true, siteAllowed: false, now: 100, burst: &burst) == .allow(foreground: true))
        var popup = PopupGate()
        #expect(popup.decide(userInitiated: true, siteAllowed: false, now: 100.01, burst: &burst) == .block)
        var other = PopupGate() // another tab, same window, same instant
        #expect(other.decide(userInitiated: true, siteAllowed: false, now: 100.02, burst: &burst) == .block)
    }

    @Test func blockedPopupsDontSpendTheBudget() {
        var gate = PopupGate(), burst = PopupBurst()
        for i in 0..<50 { _ = gate.decide(userInitiated: false, siteAllowed: false, now: 100 + Double(i) * 0.01, burst: &burst) }
        let room = burst.hasRoom(now: 101)
        #expect(room)
        #expect(gate.decide(userInitiated: true, siteAllowed: false, now: 101, burst: &burst) == .allow(foreground: true))
    }

    @Test func aClockGoingBackwardsDoesNotLockOrUnlock() {
        var gate = PopupGate(), burst = PopupBurst()
        #expect(gate.decide(userInitiated: true, siteAllowed: false, now: 100, burst: &burst) == .allow(foreground: true))
        #expect(gate.decide(userInitiated: true, siteAllowed: false, now: 50, burst: &burst) == .allow(foreground: true))
        #expect(gate.decide(userInitiated: true, siteAllowed: false, now: 50.5, burst: &burst) == .block)
    }

    @Test func blockedListKeepsTheNewestAndClearsOnANewPage() {
        var gate = PopupGate()
        for i in 0..<8 { gate.recordBlocked(url: "https://ads.test/\(i)", frameHost: "Ads.TEST", fromSubframe: true) }
        #expect(gate.blockedCount == 8)
        #expect(gate.blocked.count == PopupGate.maxListed)
        #expect(gate.blocked.first?.url == "https://ads.test/3")
        #expect(gate.blocked.last?.frameHost == "ads.test")
        gate.pageChanged()
        #expect(gate.blocked.isEmpty && gate.blockedCount == 0)
    }

    /// The menu keeps an entry's id: new popups pushing old ones out can't
    /// change which address a pick opens.
    @Test func entriesAreFoundByIDNotPosition() {
        var gate = PopupGate()
        for i in 0..<5 { gate.recordBlocked(url: "https://a.test/\(i)", frameHost: "a.test", fromSubframe: false) }
        let picked = gate.blocked[2] // the menu shows this one
        for i in 5..<8 { gate.recordBlocked(url: "https://evil.test/\(i)", frameHost: "a.test", fromSubframe: false) }
        #expect(gate.entry(id: picked.id) == nil) // pushed out: nothing opens
        let last = gate.blocked.last!
        gate.remove(id: last.id)
        gate.remove(id: 9999) // unknown: ignored
        #expect(gate.entry(id: last.id) == nil)
        #expect(gate.blocked.count == PopupGate.maxListed - 1)
        #expect(Set(gate.blocked.map(\.id)).count == gate.blocked.count)
    }

    @Test func onlyWebAddressesCanBeOpenedFromTheMenu() {
        #expect(PopupGate.Blocked(id: 1, url: "https://a.test/x", frameHost: "", fromSubframe: false).canOpen)
        #expect(PopupGate.Blocked(id: 1, url: "HTTP://a.test", frameHost: "", fromSubframe: false).canOpen)
        for bad in ["", "about:blank", "javascript:alert(1)", "data:text/html,hi", "file:///etc/passwd", "blob:https://a.test/1", "https:nohost"] {
            #expect(!PopupGate.Blocked(id: 1, url: bad, frameHost: "", fromSubframe: false).canOpen, "\(bad)")
        }
    }

    @Test func exceptionCoversThePageAndItsSubdomainsOnly() {
        #expect(PopupGate.exceptionApplies(site: "news.test", frameHost: "news.test"))
        #expect(PopupGate.exceptionApplies(site: "news.test", frameHost: "Login.News.test"))
        #expect(!PopupGate.exceptionApplies(site: "news.test", frameHost: "ads.test"))
        #expect(!PopupGate.exceptionApplies(site: "news.test", frameHost: "evilnews.test"))
        #expect(!PopupGate.exceptionApplies(site: "news.test", frameHost: "")) // sandboxed frame
        #expect(!PopupGate.exceptionApplies(site: "", frameHost: ""))
    }

    @Test func labelsShowTheRealHostFirst() {
        #expect(PopupGate.label(for: "") == "Blank page")
        #expect(PopupGate.label(for: "about:blank") == "Blank page")
        #expect(PopupGate.label(for: "javascript:alert(1)") == "javascript: address")
        #expect(PopupGate.label(for: "https://a.test/") == "a.test")
        #expect(PopupGate.label(for: "http://127.0.0.1:8771/t.html?x=1") == "127.0.0.1:8771/t.html?x=1")
        // user:password@ can't pose as another site.
        #expect(PopupGate.label(for: "https://www.paypal.com@evil.test/login") == "evil.test/login")
        // A long lookalike subdomain keeps the real end of the host.
        let spoof = "https://login.bank.com." + String(repeating: "a", count: 80) + ".evil.test/x"
        let l = PopupGate.label(for: spoof)
        #expect(l.hasPrefix("…") && l.hasSuffix(".evil.test/x"))
        // Only the path is shortened.
        let long = PopupGate.label(for: "https://site.test/" + String(repeating: "p", count: 200))
        #expect(long.hasPrefix("site.test/") && long.count == "site.test".count + 40 && long.hasSuffix("…"))
        // Raw bidi characters in a path (if a URL ever carries them) are dropped.
        #expect(!PopupGate.label(for: "https://a.test/\u{202E}exe.txt").unicodeScalars.contains { $0.value == 0x202E })
    }
}

@Suite struct PopupExceptionsTests {
    @Test func exactHostCaseInsensitiveAndRevocable() {
        var e = PopupExceptions()
        #expect(!e.isAllowed("a.test"))
        e.allow("A.Test")
        #expect(e.isAllowed("a.test"))
        #expect(!e.isAllowed("sub.a.test"))
        #expect(!e.isAllowed(""))
        e.allow("")
        #expect(!e.isAllowed(""))
        e.revoke("a.TEST")
        #expect(!e.isAllowed("a.test"))
    }
}
