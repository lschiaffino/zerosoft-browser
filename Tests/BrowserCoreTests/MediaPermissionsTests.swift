import Foundation
import Testing
@testable import BrowserCore

@Suite struct MediaPermissionsTests {
    private func decide(scheme: String = "https", frame: String = "meet.test", top: String = "meet.test",
                        kind: MediaRequestKind = .camera, front: Bool = true, busy: Bool = false,
                        consent: MediaConsent = MediaConsent(), tab: MediaTabState = MediaTabState()) -> MediaPermissionPolicy.Decision {
        MediaPermissionPolicy.decide(frameScheme: scheme, frameSite: frame, topSite: top, kind: kind,
                                     isFrontTab: front, busy: busy, consent: consent, tab: tab)
    }

    @Test func siteKey() {
        #expect(MediaSite.key(URL(string: "https://Meet.Test./x")) == "meet.test")
        #expect(MediaSite.key(URL(string: "https://meet.test:443/")) == "meet.test")
        #expect(MediaSite.key(URL(string: "http://localhost:3000/")) == "localhost:3000")
        #expect(MediaSite.key(scheme: "http", host: "localhost", port: 80) == "localhost")
        #expect(MediaSite.key(scheme: "https", host: "::1", port: 8443) == "[::1]:8443")
        // WebKit's origin says "[::1]", URL.host says "::1": one key.
        #expect(MediaSite.key(scheme: "http", host: "[::1]", port: 3000) == "[::1]:3000")
        #expect(MediaSite.key(scheme: "https", host: "[::1]", port: 443) == "::1")
        #expect(MediaSite.key(URL(string: "https://[::1]/")) == MediaSite.key(scheme: "https", host: "[::1]", port: 0))
        #expect(MediaSite.key(scheme: "https", host: "", port: 443) == "")
        #expect(MediaSite.key(nil) == "")
    }

    @Test func frontTabOnSecureSiteIsAsked() {
        #expect(decide() == .ask)
        #expect(decide(scheme: "http", frame: "localhost:3000", top: "localhost:3000") == .ask)
        #expect(decide(scheme: "http", frame: "[::1]:3000", top: "[::1]:3000") == .ask)
    }

    @Test func refusedWithoutAsking() {
        #expect(decide(front: false) == .deny(.backgroundTab))
        #expect(decide(busy: true) == .deny(.busy))
        #expect(decide(frame: "") == .deny(.noSite))
        #expect(decide(top: "") == .deny(.noSite))
        #expect(decide(scheme: "http", frame: "meet.test") == .deny(.notSecure))
        #expect(decide(scheme: "file") == .deny(.notSecure))
        // A public host on a port isn't local because of the port.
        #expect(decide(scheme: "http", frame: "evil.test:8080", top: "evil.test:8080") == .deny(.notSecure))
        // Only this Mac counts as secure over http, not names the LAN answers for.
        #expect(decide(scheme: "http", frame: "printer.local", top: "printer.local") == .deny(.notSecure))
        #expect(decide(scheme: "http", frame: "192.168.1.5:8080", top: "192.168.1.5:8080") == .deny(.notSecure))
        #expect(decide(scheme: "http", frame: "127.0.0.1:8080", top: "127.0.0.1:8080") == .ask)
        #expect(decide(scheme: "http", frame: "app.localhost", top: "app.localhost") == .ask)
        #expect(decide(scheme: "http", frame: "127.evil.test", top: "127.evil.test") == .deny(.notSecure))
    }

    @Test func grantIsPerDeviceAndPerPair() {
        var c = MediaConsent()
        c.allow(frame: "meet.test", top: "meet.test", kind: .camera)
        #expect(decide(kind: .camera, consent: c) == .grant)
        #expect(decide(kind: .microphone, consent: c) == .ask, "camera doesn't allow the microphone")
        #expect(decide(kind: .cameraAndMicrophone, consent: c) == .ask)
        c.allow(frame: "meet.test", top: "meet.test", kind: .microphone)
        #expect(decide(kind: .cameraAndMicrophone, consent: c) == .grant)
        // The same frame embedded in another site is asked again.
        #expect(decide(frame: "meet.test", top: "news.test", consent: c) == .ask)
        // A grant doesn't need a free window.
        #expect(decide(busy: true, consent: c) == .grant)
        // A background tab never gets the device, even with a grant.
        #expect(decide(front: false, consent: c) == .deny(.backgroundTab))
    }

    @Test func emptySitesAreNeverRemembered() {
        var c = MediaConsent()
        c.allow(frame: "", top: "meet.test", kind: .camera)
        c.allow(frame: "meet.test", top: "", kind: .camera)
        #expect(c.isEmpty)
    }

    @Test func refusalLastsUntilTypedNavigation() {
        var t = MediaTabState()
        t.didAsk()
        t.refuse(frame: "meet.test", top: "meet.test", kind: .microphone)
        #expect(decide(kind: .microphone, tab: t) == .deny(.refusedBefore))
        #expect(decide(kind: .cameraAndMicrophone, tab: t) == .deny(.refusedBefore))
        #expect(decide(kind: .camera, tab: t) == .ask, "refusing the microphone doesn't refuse the camera")
        t.userNavigated()
        #expect(decide(kind: .microphone, tab: t) == .ask)
        #expect(t.questionsThisPage == 0)
    }

    @Test func questionBudget() {
        var t = MediaTabState()
        for _ in 0..<MediaTabState.maxQuestionsPerPage { t.didAsk() }
        #expect(decide(tab: t) == .deny(.tooManyQuestions))
        var c = MediaConsent()
        c.allow(frame: "meet.test", top: "meet.test", kind: .camera)
        #expect(decide(consent: c, tab: t) == .grant, "a grant still works after the budget is used up")
        // Same site: the count stays. Another site in the same tab: a new count.
        var u = MediaTabState()
        u.enter(top: "a.test")
        for _ in 0..<MediaTabState.maxQuestionsPerPage { u.didAsk() }
        u.enter(top: "a.test")
        #expect(u.questionsThisPage == MediaTabState.maxQuestionsPerPage)
        u.refuse(frame: "a.test", top: "a.test", kind: .camera)
        u.enter(top: "call.test")
        #expect(u.questionsThisPage == 0)
        #expect(u.wasRefused(frame: "a.test", top: "a.test", kind: .camera), "refusals survive a site change")
    }

    @Test func revokeOnTop() {
        var c = MediaConsent()
        c.allow(frame: "meet.test", top: "meet.test", kind: .camera)
        c.allow(frame: "widget.test", top: "meet.test", kind: .microphone)
        c.allow(frame: "widget.test", top: "news.test", kind: .camera)
        #expect(c.allowedDevices(onTop: "meet.test") == [.camera, .microphone])
        c.revoke(onTop: "meet.test")
        #expect(c.allowedDevices(onTop: "meet.test").isEmpty)
        #expect(c.isAllowed(frame: "widget.test", top: "news.test", kind: .camera))
    }

    @Test func privateWindowStartsWithoutGrants() {
        var normal = SiteExceptions()
        normal.media.allow(frame: "meet.test", top: "meet.test", kind: .camera)
        let priv = normal.forPrivateWindow()
        #expect(!priv.media.isAllowed(frame: "meet.test", top: "meet.test", kind: .camera))
        #expect(normal.media.isAllowed(frame: "meet.test", top: "meet.test", kind: .camera))
    }

    @Test func titles() {
        #expect(MediaPermissionPolicy.title(frameSite: "meet.test", topSite: "meet.test", kind: .cameraAndMicrophone)
                == "Allow \u{201C}meet.test\u{201D} to use your camera and microphone?")
        #expect(MediaPermissionPolicy.title(frameSite: "widget.test", topSite: "news.test", kind: .microphone)
                == "Allow \u{201C}widget.test\u{201D}, embedded in \u{201C}news.test\u{201D}, to use your microphone?")
    }
}
