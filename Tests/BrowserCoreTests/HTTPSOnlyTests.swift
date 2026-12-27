import Foundation
import Testing
@testable import BrowserCore

@Suite struct HTTPSOnlyTests {
    private func u(_ s: String) -> URL { URL(string: s)! }

    @Test func publicHTTPIsUpgraded() {
        let p = HTTPSOnlyPolicy()
        #expect(p.decide(u("http://example.com/a?b=1#c"), upgrading: []) == .upgrade(u("https://example.com/a?b=1#c")))
        #expect(p.decide(u("http://example.com:80/"), upgrading: []) == .upgrade(u("https://example.com/")))
        #expect(p.decide(u("http://example.com:8080/x"), upgrading: []) == .upgrade(u("https://example.com:8080/x")))
        #expect(p.decide(u("HTTP://Example.COM/"), upgrading: []) != .allow)
        #expect(p.decide(u("http://8.8.8.8/"), upgrading: []) == .upgrade(u("https://8.8.8.8/")))
    }

    @Test func httpsAndOtherSchemesPassThrough() {
        let p = HTTPSOnlyPolicy()
        for s in ["https://example.com/", "about:blank", "data:text/html,hi", "file:///tmp/a.html", "blob:https://a.test/1"] {
            #expect(p.decide(u(s), upgrading: []) == .allow, "\(s)")
        }
    }

    @Test func localHostsAreExempt() {
        let p = HTTPSOnlyPolicy()
        for s in ["http://localhost:3000/", "http://app.localhost/", "http://127.0.0.1:8765/page.html", "http://10.0.0.1/",
                  "http://192.168.1.1/", "http://172.16.0.1/", "http://172.31.255.255/", "http://169.254.1.1/",
                  "http://printer.local/", "http://nas.home.arpa/", "http://router/",
                  "http://[::1]:8080/", "http://[fe80::1]/", "http://[fd00::1]/", "http://wiki.internal/"] {
            #expect(p.decide(u(s), upgrading: []) == .allow, "\(s)")
        }
    }

    @Test func lookalikePublicHostsAreNotExempt() {
        // Names that contain local-looking parts but resolve publicly.
        for h in ["localhost.evil.com", "127.0.0.1.nip.io", "172.32.0.1", "192.169.1.1", "local.example.com", "10.example.com",
                  "1.2.3", "256.1.1.1", "fc.example.com"] {
            #expect(!HTTPSOnlyPolicy.isLocal(h), "\(h)")
        }
    }

    @Test func downgradeRedirectAsksInsteadOfLooping() {
        let p = HTTPSOnlyPolicy()
        // https://example.com redirected to http://example.com/login while we were upgrading it.
        #expect(p.decide(u("http://example.com/login"), upgrading: ["example.com"]) == .ask(u("http://example.com/login")))
        // A different host is still upgraded.
        #expect(p.decide(u("http://other.test/"), upgrading: ["example.com"]) == .upgrade(u("https://other.test/")))
    }

    @Test func exceptionsArePerHostAndCaseInsensitive() {
        var p = HTTPSOnlyPolicy()
        p.allowHTTP(for: "Old.Example.com")
        #expect(p.decide(u("http://old.example.com/x"), upgrading: ["old.example.com"]) == .allow)
        #expect(p.isAllowedOverHTTP("OLD.example.com"))
        // Subdomains and parents are not covered.
        #expect(p.decide(u("http://www.old.example.com/"), upgrading: []) == .upgrade(u("https://www.old.example.com/")))
        #expect(p.decide(u("http://example.com/"), upgrading: []) == .upgrade(u("https://example.com/")))
    }

    @Test func fallbackIsOfferedOnlyForErrorsWhereHTTPCouldWork() {
        let offer = { (code: Int) in HTTPSOnlyPolicy.shouldOfferHTTP(afterErrorDomain: NSURLErrorDomain, code: code) }
        #expect(offer(NSURLErrorSecureConnectionFailed))
        #expect(offer(NSURLErrorServerCertificateUntrusted))
        #expect(offer(NSURLErrorServerCertificateHasBadDate))
        #expect(offer(NSURLErrorCannotConnectToHost))
        #expect(offer(NSURLErrorTimedOut))
        #expect(!offer(NSURLErrorCancelled))
        #expect(!offer(NSURLErrorCannotFindHost))
        #expect(!offer(NSURLErrorNotConnectedToInternet))
        // WebKit's own errors (e.g. "frame load interrupted" 102) never trigger it.
        #expect(!HTTPSOnlyPolicy.shouldOfferHTTP(afterErrorDomain: "WebKitErrorDomain", code: 102))
    }

    @Test func onlyBrokenHTTPSStatusesCountAsFailure() {
        #expect(HTTPSOnlyPolicy.isBrokenHTTPSStatus(421))
        #expect(HTTPSOnlyPolicy.isBrokenHTTPSStatus(526))
        for code in [200, 301, 401, 403, 404, 500, 503] { #expect(!HTTPSOnlyPolicy.isBrokenHTTPSStatus(code), "\(code)") }
    }

    @Test func formPostsAreNotResentSilently() {
        #expect(HTTPSOnlyPolicy.canUpgradeSilently(method: "GET"))
        #expect(HTTPSOnlyPolicy.canUpgradeSilently(method: nil))
        #expect(HTTPSOnlyPolicy.canUpgradeSilently(method: "head"))
        #expect(!HTTPSOnlyPolicy.canUpgradeSilently(method: "POST"))
        #expect(!HTTPSOnlyPolicy.canUpgradeSilently(method: "PUT"))
    }

    @Test func carrierGradeNATIsNotTreatedAsLocal() {
        #expect(!HTTPSOnlyPolicy.isLocal("100.64.0.1"))
        #expect(!HTTPSOnlyPolicy.isLocal("100.100.1.1"))
    }

    @Test func promptGateStopsAPageFromNaggingTheUser() {
        // A hostile page loops location = "http://victim-N/…" hoping for Continue.
        var g = HTTPPromptGate()
        #expect(g.shouldAsk(host: "shop.example"))
        g.declined(host: "Shop.Example")
        #expect(!g.shouldAsk(host: "shop.example")) // same host: never again in this tab
        #expect(g.shouldAsk(host: "b.example"))
        g.declined(host: "b.example")
        g.declined(host: "c.example")
        #expect(!g.shouldAsk(host: "d.example")) // three declines: the tab stops asking
    }

    @Test func disabledAllowsEverything() {
        let p = HTTPSOnlyPolicy(enabled: false)
        #expect(p.decide(u("http://example.com/"), upgrading: []) == .allow)
    }
}
