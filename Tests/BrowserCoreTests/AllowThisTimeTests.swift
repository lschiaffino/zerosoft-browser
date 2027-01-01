import Foundation
import Testing
@testable import BrowserCore

/// Allow This Time: a grant for the page on screen only, kept by the tab
/// (`thisPage`), never in the window set's remembered grants.
@Suite struct AllowThisTimeTests {
    private func media(kind: MediaRequestKind = .camera, frame: String = "meet.test", top: String = "meet.test",
                       front: Bool = true, tab: MediaTabState = MediaTabState(),
                       thisPage: MediaConsent) -> MediaPermissionPolicy.Decision {
        MediaPermissionPolicy.decide(frameScheme: "https", frameSite: frame, topSite: top, kind: kind,
                                     isFrontTab: front, busy: false, consent: MediaConsent(), tab: tab, thisPage: thisPage)
    }

    @Test func thisPageGrantCoversOnlyThatPairAndDevice() {
        var page = MediaConsent()
        page.allow(frame: "meet.test", top: "meet.test", kind: .camera)
        #expect(media(thisPage: page) == .grant)
        #expect(media(kind: .microphone, thisPage: page) == .ask)
        #expect(media(kind: .cameraAndMicrophone, thisPage: page) == .ask)
        // The same widget embedded in another page is another pair.
        #expect(media(frame: "meet.test", top: "news.test", thisPage: page) == .ask)
        // An empty page set (the next page after a commit) asks again.
        #expect(media(thisPage: MediaConsent()) == .ask)
    }

    @Test func thisPageGrantStillNeedsTheFrontTabAndASecureFrame() {
        var page = MediaConsent()
        page.allow(frame: "meet.test", top: "meet.test", kind: .camera)
        #expect(media(front: false, thisPage: page) == .deny(.backgroundTab))
        #expect(MediaPermissionPolicy.decide(frameScheme: "http", frameSite: "meet.test", topSite: "meet.test", kind: .camera,
                                             isFrontTab: true, busy: false, consent: MediaConsent(), tab: MediaTabState(),
                                             thisPage: page) == .deny(.notSecure))
    }

    @Test func locationThisPage() {
        var page = LocationConsent()
        page.allow(frame: "maps.test", top: "maps.test")
        let d = { (p: LocationConsent, top: String) in
            LocationPermissionPolicy.decide(frameScheme: "https", frameSite: "maps.test", topSite: top, isFrontTab: true, busy: false,
                                            consent: LocationConsent(), tab: LocationTabState(), questions: MediaTabState(), thisPage: p)
        }
        #expect(d(page, "maps.test") == .grant)
        #expect(d(page, "news.test") == .ask)
        #expect(d(LocationConsent(), "maps.test") == .ask)
        page.revoke(onTop: "maps.test")
        #expect(d(page, "maps.test") == .ask)
    }

    @Test func answersInAlertOrder() {
        typealias A = MediaPermissionPolicy.Answer
        // Don't Allow first: it is the default button (Return).
        #expect(A.inAlertOrder.map(\.title) == ["Don\u{2019}t Allow", "Allow This Time", "Allow"])
        #expect(A.forResponse(1000) == .dontAllow)
        #expect(A.forResponse(1001) == .allowThisTime)
        #expect(A.forResponse(1002) == .allow)
        // Sheet ended without a button (tab switch, close, navigation): no answer.
        #expect(A.forResponse(0) == nil)
        #expect(A.forResponse(-1000) == nil)
        #expect(A.forResponse(1003) == nil)
    }

    @Test func questionTextSaysHowLongEachLasts() {
        let t = MediaPermissionPolicy.lasts(isPrivate: false)
        #expect(t.contains("Allow This Time lasts while this page is open"))
        #expect(t.contains("Allow lasts until you quit"))
        #expect(MediaPermissionPolicy.lasts(isPrivate: true).contains("until you close this private window"))
        #expect(LocationPermissionPolicy.detail(isPrivate: false).contains("Allow This Time"))
    }

    @Test func siteInfoNotes() {
        let n = MediaPermissionPolicy.allowedNote
        #expect(n([], [], false) == nil)
        #expect(n([.camera], [], false) == "Camera: allowed until you quit.")
        #expect(n([], [.camera, .microphone], false) == "Camera and microphone: allowed while this page is open.")
        // One frame allowed until quit, another on this page only: both said.
        #expect(n([.camera], [.camera], true)
                == "Camera: allowed until you close this private window. Camera: allowed while this page is open.")
        #expect(n([.camera], [.microphone], false)
                == "Camera: allowed until you quit. Microphone: allowed while this page is open.")
        #expect(LocationPermissionPolicy.allowedNote(remembered: false, thisPage: false, isPrivate: false) == nil)
        #expect(LocationPermissionPolicy.allowedNote(remembered: false, thisPage: true, isPrivate: false)
                == "Location: allowed while this page is open.")
        #expect(LocationPermissionPolicy.allowedNote(remembered: true, thisPage: true, isPrivate: false)
                == "Location: allowed until you quit.")
    }
}
