import Foundation
import Testing
@testable import BrowserCore

@Suite struct SiteSecurityTests {
    func classify(_ s: String?, secureContent: Bool? = true, exceptions: Set<String> = []) -> SiteSecurity {
        SiteSecurity.classify(url: s.flatMap(URL.init(string:)), hasOnlySecureContent: secureContent, httpExceptions: exceptions)
    }

    @Test func httpsIsSecureUnlessItLoadedHTTPContent() {
        #expect(classify("https://example.com/") == .secure)
        #expect(classify("https://example.com/", secureContent: false) == .mixed)
        // Asleep tab: unknown subresources, the address is still https.
        #expect(classify("https://example.com/", secureContent: nil) == .secure)
    }

    @Test func plainHTTPToAPublicHostIsNotSecureAndSaysWhenAllowed() {
        #expect(classify("http://example.com/") == .notSecure(allowedByException: false))
        #expect(classify("http://Example.com/", exceptions: ["example.com"]) == .notSecure(allowedByException: true))
        #expect(classify("http://other.com/", exceptions: ["example.com"]) == .notSecure(allowedByException: false))
        // CGNAT is not local (same rule as HTTPS-only).
        #expect(classify("http://100.64.1.2/") == .notSecure(allowedByException: false))
    }

    @Test func localHTTPIsLabelledLocalNotScary() {
        for u in ["http://localhost:8080/", "http://127.0.0.1/", "http://192.168.1.10/", "http://printer.local/"] {
            #expect(classify(u) == .localHTTP, "\(u)")
        }
    }

    @Test func nonWebSchemes() {
        #expect(classify(nil) == .none)
        #expect(classify("about:blank") == .none)
        #expect(classify("file:///Users/x/page.html") == .file)
        #expect(classify("data:text/html,<h1>Bank login</h1>") == .notSecure(allowedByException: false))
        #expect(classify("javascript:alert(1)") == .notSecure(allowedByException: false))
    }

    @Test func blobURLsAreJudgedByTheirOrigin() {
        #expect(classify("blob:https://example.com/4f1c-uuid") == .secure)
        #expect(classify("blob:http://example.com/4f1c-uuid") == .notSecure(allowedByException: false))
        #expect(classify("blob:blob:https://example.com/x") == .notSecure(allowedByException: false))
        #expect(classify("blob:null/uuid") == .notSecure(allowedByException: false))
    }

    @Test func presentation() {
        #expect(SiteSecurity.secure.symbol == "lock.fill")
        #expect(SiteSecurity.secure.badge == nil)
        #expect(SiteSecurity.none.symbol == nil)
        #expect(SiteSecurity.notSecure(allowedByException: false).badge == "Not Secure")
        #expect(SiteSecurity.mixed.isWarning && !SiteSecurity.localHTTP.isWarning)
        #expect(SiteSecurity.notSecure(allowedByException: true).detail(host: "a.com").contains("You allowed http for a.com"))
        #expect(!SiteSecurity.notSecure(allowedByException: false).detail(host: "a.com").contains("You allowed"))
        #expect(SiteSecurity.notSecure(allowedByException: false).headline(host: "") == "This page is not secure")
    }

    @Test func displayHostAndLabels() {
        #expect(SiteSecurity.displayHost(for: URL(string: "blob:https://Example.com/uuid")) == "example.com")
        #expect(SiteSecurity.displayHost(for: URL(string: "https://Bank.com/x")) == "bank.com")
        #expect(SiteSecurity.displayHost(for: nil) == "")
        let labels: [SiteSecurity] = [.secure, .mixed, .localHTTP, .file, .notSecure(allowedByException: false)]
        #expect(Set(labels.map(\.accessibilityLabel)).count == 5)
    }

    @Test func revokingAnExceptionMakesHTTPSOnlyAskAgain() {
        var p = HTTPSOnlyPolicy(enabled: true)
        p.allowHTTP(for: "Example.com")
        #expect(p.isAllowedOverHTTP("example.com"))
        p.revokeHTTP(for: "EXAMPLE.com")
        #expect(!p.isAllowedOverHTTP("example.com"))
    }
}
