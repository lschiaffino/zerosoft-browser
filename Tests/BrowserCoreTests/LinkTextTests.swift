import Foundation
import Testing
@testable import BrowserCore

@Suite struct LinkTextTests {
    private func says(_ label: String?, _ target: String) -> String? {
        LinkText.mismatch(label: label, target: URL(string: target)!)
    }

    @Test func textNamingAnotherSiteWarns() {
        #expect(says("paypal.com", "https://evil.example/login") == "link text says paypal.com")
        #expect(says("https://www.chase.com/login", "http://198.51.100.7/c") == "link text says www.chase.com")
        #expect(says("  www.amazon.com  ", "https://amaz0n-deals.example/") == "link text says www.amazon.com")
        #expect(says("PayPal.COM", "https://evil.example/") == "link text says paypal.com")
        #expect(says("paypal.com/signin?x=1", "https://evil.example/") == "link text says paypal.com")
        // An IP-address target is never "the same site" as a name.
        #expect(says("bank.com", "http://203.0.113.9/") == "link text says bank.com")
    }

    @Test func sameSiteIsQuiet() {
        #expect(says("paypal.com", "https://www.paypal.com/signin") == nil)
        #expect(says("www.paypal.com", "https://paypal.com/") == nil)
        #expect(says("login.paypal.com", "https://paypal.com/") == nil)
        #expect(says("bbc.co.uk", "https://www.bbc.co.uk/news") == nil)
        #expect(says("mercadolibre.com.ar", "https://www.mercadolibre.com.ar/") == nil)
        #expect(says("paypal.com.", "https://paypal.com/") == nil)
    }

    @Test func multiLabelSuffixesAreNotOneSite() {
        // Two different sites under co.uk.
        #expect(says("bbc.co.uk", "https://evil.co.uk/") == "link text says bbc.co.uk")
    }

    @Test func clickLoggingRedirectsCompareWhereTheyLead() {
        let wrapped = "https://www.google.com/url?q=https://www.paypal.com/&sa=D"
        #expect(says("paypal.com", wrapped) == nil)
        let wrappedEvil = "https://www.google.com/url?q=https://evil.example/&sa=D"
        #expect(says("paypal.com", wrappedEvil) == "link text says paypal.com")
    }

    @Test func textThatIsNotAnAddress() {
        for label in ["Click here", "report.pdf", "main.rs", "setup.py", "README.md", "v1.2", "1.2.3.4",
                      "someone@paypal.com", "paypal . com", "paypal", "", "a..com", "-", "e.g."] {
            #expect(says(label, "https://evil.example/") == nil, "\(label)")
        }
        #expect(says(nil, "https://evil.example/") == nil)
        #expect(says(String(repeating: "a", count: 300) + ".com", "https://evil.example/") == nil)
    }

    @Test func explicitOrWwwMakesAnyTLDAnAddress() {
        #expect(says("https://example.museum", "https://evil.example/") == "link text says example.museum")
        #expect(says("www.example.rs", "https://evil.example/") == "link text says www.example.rs")
        #expect(says("example.rs", "https://evil.example/") == nil)
    }

    @Test func internationalText() {
        // Unicode text compares by its ASCII form.
        #expect(says("münchen.de", "https://xn--mnchen-3ya.de/") == nil)
        #expect(says("münchen.de", "https://evil.example/") == "link text says münchen.de")
        // Text imitating a site is shown as the address bar would: xn--.
        #expect(says("\u{0430}pple.com", "https://evil.example/")?.hasPrefix("link text says xn--") == true)
    }

    @Test func invisibleAndLookalikeCharactersDontHideTheText() {
        for label in ["pay\u{00AD}pal.com", "pay\u{200B}pal.com", "paypal\u{FF0E}com", "paypal\u{3002}com",
                      "\u{FEFF}paypal.com", "ｐａｙｐａｌ.com"] {
            #expect(says(label, "https://evil.example/") == "link text says paypal.com", "\(label.unicodeScalars.map { String($0.value, radix: 16) })")
        }
        // Decomposed accents compare as the host WebKit would load.
        #expect(says("mu\u{0308}nchen.de", "https://xn--mnchen-3ya.de/") == nil)
    }

    @Test func paddingCantPushTheTextOutOfReach() {
        let pad = String(repeating: " ", count: 500) + String(repeating: "\u{200B}", count: 500)
        #expect(says(pad + "paypal.com" + pad, "https://evil.example/") == "link text says paypal.com")
        // Whitespace inside: not one address.
        #expect(says("paypal.com and more", "https://evil.example/") == nil)
    }

    @Test func surroundingPunctuationAndPathAt() {
        for label in ["(paypal.com)", "<paypal.com>", "\"paypal.com\"", "paypal.com,", "paypal.com!", "[www.paypal.com]."] {
            #expect(says(label, "https://evil.example/")?.hasPrefix("link text says ") == true, "\(label)")
        }
        #expect(says("medium.com/@alice", "https://evil.example/") == "link text says medium.com")
        #expect(says("medium.com/@alice", "https://medium.com/@alice") == nil)
    }

    @Test func platformShortenersAndSafeLinks() {
        // Every tweet's link is t.co: the text can't be checked there.
        #expect(says("github.com/apple/swift", "https://t.co/AbC123") == nil)
        let safe = "https://eur01.safelinks.protection.outlook.com/?url=https%3A%2F%2Fwww.paypal.com%2F&data=05"
        #expect(says("paypal.com", safe) == nil)
        let safeEvil = "https://eur01.safelinks.protection.outlook.com/?url=https%3A%2F%2Fevil.example%2F&data=05"
        #expect(says("paypal.com", safeEvil) == "link text says paypal.com")
    }

    @Test func nonWebTargetsAreLeftToTheirOwnLine() {
        #expect(says("paypal.com", "javascript:void(0)") == nil)
        #expect(says("paypal.com", "mailto:a@b.example") == nil)
    }

    @Test func bubbleCombinesWarnings() {
        let l = LinkStatus.line(for: URL(string: "https://xn--pple-43d.com/")!, label: "apple.com")
        #expect(l.warning == "looks like apple.com · link text says apple.com")
        #expect(LinkStatus.line(for: URL(string: "https://evil.example/")!, label: "paypal.com").warning == "link text says paypal.com")
        #expect(LinkStatus.line(for: URL(string: "https://paypal.com/")!, label: "paypal.com").warning == nil)
    }
}
