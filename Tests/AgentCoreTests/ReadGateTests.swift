import Foundation
import Testing
@testable import AgentCore

@Suite struct ReadGateTests {
    @Test func anAnswerInTimeOnTheSameTabIsUsed() {
        var g = AgentReadGate()
        let r = g.begin()
        let verdict = g.answer(r, sameTab: true)
        #expect(verdict == .use)
        #expect(g.pending == nil)
        let told = g.timeOut(r)
        #expect(!told) // answered: the timeout says nothing
    }

    @Test func aFrozenPageTimesOutAndItsLateAnswerIsDropped() {
        var g = AgentReadGate()
        let r = g.begin()
        let told = g.timeOut(r)
        #expect(told)
        let verdict = g.answer(r, sameTab: true)
        #expect(verdict == .late)
    }

    /// Instruction typed for tab B must never run on tab A's content.
    @Test func anAnswerAfterATabSwitchIsNotUsed() {
        var g = AgentReadGate()
        let r = g.begin()
        let verdict = g.answer(r, sameTab: false)
        #expect(verdict == .tabChanged)
    }

    @Test func anOlderReadFinishingLateCantOverwriteANewerOne() {
        var g = AgentReadGate()
        let old = g.begin()
        let new = g.begin()
        let oldVerdict = g.answer(old, sameTab: true)
        #expect(oldVerdict == .superseded)
        let told = g.timeOut(old)
        #expect(!told)
        #expect(g.pending == new)
        let newVerdict = g.answer(new, sameTab: true)
        #expect(newVerdict == .use)
    }

    @Test func aFailedReadStopsWaiting() {
        var g = AgentReadGate()
        let r = g.begin()
        g.fail(r)
        let told = g.timeOut(r)
        #expect(!told)
        let verdict = g.answer(r, sameTab: true)
        #expect(verdict == .late)
    }

    @Test func messagesNameTheSiteAndPromiseNothingWasSent() {
        #expect(AgentReadText.notResponding(host: "scam.test").hasPrefix("scam.test isn\u{2019}t responding"))
        #expect(AgentReadText.notResponding(host: "").contains("Nothing was read or sent"))
    }
}
