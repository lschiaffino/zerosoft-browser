import Foundation
import Testing
@testable import BrowserCore

@Suite struct FormResubmissionTests {
    @Test func whatCountsAsSendingAgain() {
        #expect(FormResubmission.resends(.formResubmitted, method: "POST"))
        #expect(FormResubmission.resends(.formResubmitted, method: nil))
        #expect(FormResubmission.resends(.reload, method: "POST"))
        #expect(FormResubmission.resends(.reload, method: "post"))
        #expect(FormResubmission.resends(.backForward, method: "POST"))
        #expect(!FormResubmission.resends(.reload, method: "GET"))
        #expect(!FormResubmission.resends(.reload, method: nil))
        #expect(!FormResubmission.resends(.backForward, method: "GET"))
        // A new form submission is the user's own action, not a re-send.
        #expect(!FormResubmission.resends(.other, method: "POST"))
    }

    @Test func userAlwaysAsked() {
        var g = FormResubmissionGate()
        for _ in 0..<5 {
            #expect(g.decide(userStarted: true, canAsk: true) == .ask)
            g.answered(send: false)
        }
    }

    @Test func oneQuestionAtATime() {
        var g = FormResubmissionGate()
        #expect(g.decide(userStarted: true, canAsk: true) == .ask)
        #expect(g.asking)
        #expect(g.decide(userStarted: true, canAsk: true) == .refuse)
        #expect(g.decide(userStarted: false, canAsk: true) == .refuse)
        g.answered(send: true)
        #expect(!g.asking)
        #expect(g.decide(userStarted: true, canAsk: true) == .ask)
    }

    @Test func refusedWhenItCantBeAsked() {
        var g = FormResubmissionGate()
        #expect(g.decide(userStarted: true, canAsk: false) == .refuse)
        #expect(!g.asking)
        // A refused page-started one doesn't use up the page's question.
        #expect(g.decide(userStarted: false, canAsk: false) == .refuse)
        #expect(g.decide(userStarted: false, canAsk: true) == .ask)
    }

    @Test func pageGetsOneQuestionPerPage() {
        var g = FormResubmissionGate()
        #expect(g.decide(userStarted: false, canAsk: true) == .ask)
        g.answered(send: false)
        #expect(g.decide(userStarted: false, canAsk: true) == .refuse)
        #expect(g.decide(userStarted: false, canAsk: true) == .refuse)
        // The user can still reload it themselves.
        #expect(g.decide(userStarted: true, canAsk: true) == .ask)
        g.answered(send: false)
        #expect(g.decide(userStarted: false, canAsk: true) == .refuse)
        g.userNavigated()
        #expect(g.decide(userStarted: false, canAsk: true) == .ask)
    }

    @Test func pageCantLoopBySendingNewForms() {
        // Page: posts a form of its own (commits a new page, no reset), goes
        // back to a form result, asks; repeat. Only the first one asks.
        var g = FormResubmissionGate()
        var asked = 0
        for _ in 0..<10 {
            if g.decide(userStarted: false, canAsk: true) == .ask { asked += 1; g.answered(send: false) }
        }
        #expect(asked == 1)
    }

    @Test func userCancelSilencesThePage() {
        var g = FormResubmissionGate()
        #expect(g.decide(userStarted: true, canAsk: true) == .ask)
        g.answered(send: false)
        #expect(g.decide(userStarted: false, canAsk: true) == .refuse)
    }

    @Test func pageQuestionUsedUpEvenAfterSend() {
        var g = FormResubmissionGate()
        #expect(g.decide(userStarted: false, canAsk: true) == .ask)
        g.answered(send: true)
        #expect(g.decide(userStarted: false, canAsk: true) == .refuse)
        #expect(g.decide(userStarted: true, canAsk: true) == .ask)
        g.answered(send: true)
        g.userNavigated()
        #expect(g.decide(userStarted: false, canAsk: true) == .ask)
    }
}
