import Testing
@testable import BrowserCore

@Suite struct GeolocationTests {
    private func decide(scheme: String = "https", frame: String = "maps.example", top: String = "maps.example",
                        front: Bool = true, busy: Bool = false, consent: LocationConsent = LocationConsent(),
                        tab: LocationTabState = LocationTabState(), questions: MediaTabState = MediaTabState()) -> MediaPermissionPolicy.Decision {
        LocationPermissionPolicy.decide(frameScheme: scheme, frameSite: frame, topSite: top, isFrontTab: front, busy: busy,
                                        consent: consent, tab: tab, questions: questions)
    }

    @Test func asksTheFrontTabOfASecureSite() {
        #expect(decide() == .ask)
        #expect(decide(scheme: "http", frame: "127.0.0.1:8835", top: "127.0.0.1:8835") == .ask)
        #expect(decide(scheme: "http", frame: "localhost:3000", top: "localhost:3000") == .ask)
    }

    @Test func refusedWithoutAQuestion() {
        #expect(decide(scheme: "http") == .deny(.notSecure))
        #expect(decide(scheme: "http", frame: "printer.local", top: "printer.local") == .deny(.notSecure))
        #expect(decide(frame: "") == .deny(.noSite)) // sandboxed or data: frame
        #expect(decide(front: false) == .deny(.backgroundTab))
        #expect(decide(busy: true) == .deny(.busy))
    }

    @Test func grantIsPerFrameAndPagePair() {
        var c = LocationConsent()
        c.allow(frame: "maps.example", top: "maps.example")
        #expect(decide(consent: c) == .grant)
        // The same widget embedded on another site asks again.
        #expect(decide(frame: "maps.example", top: "news.example", consent: c) == .ask)
        // Another frame on the allowed page asks too.
        #expect(decide(frame: "ads.example", top: "maps.example", consent: c) == .ask)
        #expect(c.isAllowed(onTop: "maps.example"))
        #expect(!c.isAllowed(onTop: "news.example"))
        c.revoke(onTop: "maps.example")
        #expect(c.isEmpty)
        #expect(decide(consent: c) == .ask)
        // Empty sites are never stored.
        c.allow(frame: "", top: "maps.example")
        #expect(c.isEmpty)
    }

    @Test func refusalLastsUntilYouTypeAnAddress() {
        var t = LocationTabState()
        t.refuse(frame: "maps.example", top: "maps.example")
        #expect(decide(tab: t) == .deny(.refusedBefore))
        #expect(decide(frame: "other.example", top: "other.example", tab: t) == .ask)
        t.userNavigated()
        #expect(decide(tab: t) == .ask)
    }

    @Test func sharesTheTabsQuestionBudgetWithTheCamera() {
        var q = MediaTabState()
        q.committed(top: "maps.example", byUser: true)
        for _ in 0..<MediaTabState.maxQuestionsPerPage { q.didAsk() }
        #expect(decide(questions: q) == .deny(.tooManyQuestions))
        // A remembered grant still works once the budget is spent.
        var c = LocationConsent()
        c.allow(frame: "maps.example", top: "maps.example")
        #expect(decide(consent: c, questions: q) == .grant)
    }

    @Test func onlyNotNowRefusalsWait() {
        // A background tab or another sheet: the request waits to be asked.
        #expect(MediaPermissionPolicy.waitsToAsk(.backgroundTab))
        #expect(MediaPermissionPolicy.waitsToAsk(.busy))
        // Real refusals are answered at once.
        for r in [MediaPermissionPolicy.Reason.noSite, .notSecure, .refusedBefore, .tooManyQuestions] {
            #expect(!MediaPermissionPolicy.waitsToAsk(r))
        }
    }

    @Test func privateWindowsStartWithNoLocationGrant() {
        var normal = SiteExceptions()
        normal.location.allow(frame: "maps.example", top: "maps.example")
        #expect(normal.forPrivateWindow().location.isEmpty)
    }

    @Test func questionText() {
        #expect(LocationPermissionPolicy.title(frameSite: "maps.example", topSite: "maps.example")
                == "Allow \u{201C}maps.example\u{201D} to use your location?")
        #expect(LocationPermissionPolicy.title(frameSite: "widget.example", topSite: "news.example")
                == "Allow \u{201C}widget.example\u{201D}, embedded in \u{201C}news.example\u{201D}, to use your location?")
        #expect(LocationPermissionPolicy.detail(isPrivate: true).contains("until you close this private window"))
        #expect(LocationPermissionPolicy.detail(isPrivate: false).contains("until you quit"))
    }
}
