import Foundation
import Testing
@testable import BrowserCore

@Suite struct SiteExceptionsTests {
    private func normalSet() -> SiteExceptions {
        var s = SiteExceptions()
        s.https.allowHTTP(for: "old-router.example")
        s.popups.allow("bank.example")
        s.downloads.allow("files.example")
        s.downloads.deny("spam.example")
        return s
    }

    @Test func privateWindowAsksAgainForPlainHTTP() {
        let p = normalSet().forPrivateWindow()
        #expect(p.https.exceptions.isEmpty)
        #expect(!p.https.isAllowedOverHTTP("old-router.example"))
        let url = URL(string: "http://old-router.example/")!
        #expect(p.https.decide(url, upgrading: []) == .upgrade(URL(string: "https://old-router.example/")!))
    }

    @Test func privateWindowKeepsHTTPSOnlyOnOrOff() {
        #expect(normalSet().forPrivateWindow().https.enabled)
        let off = SiteExceptions(https: HTTPSOnlyPolicy(enabled: false)).forPrivateWindow()
        #expect(!off.https.enabled)
    }

    @Test func privateWindowStartsWithPopupAndDownloadAnswers() {
        let p = normalSet().forPrivateWindow()
        #expect(p.popups.isAllowed("bank.example"))
        #expect(p.downloads.decide(site: "files.example") == .allow)
        #expect(p.downloads.decide(site: "spam.example") == .deny)
        #expect(p.downloads.decide(site: "new.example") == .ask)
    }

    @Test func answersInAPrivateWindowStayThere() {
        let normal = normalSet()
        var p = normal.forPrivateWindow()
        p.https.allowHTTP(for: "secret.example")
        p.popups.allow("secret.example")
        p.popups.revoke("bank.example")
        p.downloads.allow("secret.example")
        #expect(!normal.https.isAllowedOverHTTP("secret.example"))
        #expect(!normal.popups.isAllowed("secret.example"))
        #expect(normal.popups.isAllowed("bank.example"))
        #expect(normal.downloads.decide(site: "secret.example") == .ask)
        // Another private window, opened later, starts from the normal set only.
        let p2 = normal.forPrivateWindow()
        #expect(!p2.https.isAllowedOverHTTP("secret.example"))
        #expect(!p2.popups.isAllowed("secret.example"))
        #expect(p2.downloads.decide(site: "secret.example") == .ask)
    }
}
