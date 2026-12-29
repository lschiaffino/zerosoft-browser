import Foundation
import Testing
@testable import BrowserCore

@Suite struct PagePrintTests {
    @Test func frontTabWithNothingUp() {
        let g = PagePrintGate()
        #expect(g.allows(isFrontTab: true, busy: false, silenced: false, now: 0))
        #expect(!g.allows(isFrontTab: false, busy: false, silenced: false, now: 0))
        #expect(!g.allows(isFrontTab: true, busy: true, silenced: false, now: 0))
        #expect(!g.allows(isFrontTab: true, busy: false, silenced: true, now: 0))
    }

    @Test func oneAtATime() {
        var g = PagePrintGate()
        g.didShow()
        #expect(!g.allows(isFrontTab: true, busy: false, silenced: false, now: 100))
        g.didClose(now: 100)
        #expect(g.allows(isFrontTab: true, busy: false, silenced: false, now: 103))
    }

    @Test func cooldownAfterClose() {
        var g = PagePrintGate()
        g.didShow()
        g.didClose(now: 10)
        #expect(!g.allows(isFrontTab: true, busy: false, silenced: false, now: 10))
        #expect(!g.allows(isFrontTab: true, busy: false, silenced: false, now: 11.9))
        #expect(g.allows(isFrontTab: true, busy: false, silenced: false, now: 12))
    }

    @Test func capPerPageUntilUserNavigates() {
        var g = PagePrintGate()
        var now: TimeInterval = 0
        var shown = 0
        for _ in 0..<10 {
            if g.allows(isFrontTab: true, busy: false, silenced: false, now: now) { shown += 1; g.didShow(); g.didClose(now: now) }
            now += 5
        }
        #expect(shown == PagePrintGate.maxPerPage)
        g.userNavigated()
        #expect(g.allows(isFrontTab: true, busy: false, silenced: false, now: now))
        // Typing an address also clears the cooldown.
        g.didShow(); g.didClose(now: now)
        g.userNavigated()
        #expect(g.allows(isFrontTab: true, busy: false, silenced: false, now: now))
    }
}
