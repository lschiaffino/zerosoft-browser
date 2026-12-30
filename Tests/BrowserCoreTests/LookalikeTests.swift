import Foundation
import Testing
@testable import BrowserCore

@Suite struct LookalikeTests {
    private func ace(_ label: String) -> String { Punycode.encodeLabel(label)! }

    @Test func unicodeLookalikesNameTheSite() {
        // Cyrillic а in apple, Cyrillic о in google, accent in mercadolibre.
        #expect(Lookalike.match(host: "\(ace("аpple")).com") == .init(name: "apple", site: "apple.com"))
        #expect(Lookalike.match(host: "xn--pple-43d.com")?.site == "apple.com")
        #expect(Lookalike.match(host: "www.\(ace("gооgle")).com")?.site == "google.com")
        #expect(Lookalike.match(host: "\(ace("mercadolíbre")).com.ar")?.site == "mercadolibre.com")
        // Upper case and a trailing dot don't hide it.
        #expect(Lookalike.match(host: "XN--PPLE-43D.COM.")?.site == "apple.com")
    }

    @Test func asciiLookalikes() {
        #expect(Lookalike.match(host: "paypa1.com")?.site == "paypal.com")
        #expect(Lookalike.match(host: "g00gle.com")?.site == "google.com")
        #expect(Lookalike.match(host: "rnicrosoft.com")?.site == "microsoft.com")
        #expect(Lookalike.match(host: "arnazon.co.uk")?.site == "amazon.com")
        #expect(Lookalike.match(host: "login.paypa1.com.ar")?.site == "paypal.com")
        // Free hosting: the registrable name is the subdomain.
        #expect(Lookalike.match(host: "paypa1.github.io")?.site == "paypal.com")
        // A name without a known address: the warning names it anyway.
        #expect(Lookalike.match(host: "santand3r.com") == nil) // 3 isn't a lookalike letter
        #expect(Lookalike.match(host: "\(ace("santandér")).com") == .init(name: "santander", site: nil))
    }

    @Test func targetEmbedding() {
        #expect(Lookalike.match(host: "paypal.com.account-check.xyz")?.site == "paypal.com")
        #expect(Lookalike.match(host: "www.apple.com.evil.co.uk")?.site == "apple.com")
        #expect(Lookalike.match(host: "paypal-com-login.vercel.app")?.site == "paypal.com")
        #expect(Lookalike.match(host: "paypal-com.xyz")?.site == "paypal.com")
        #expect(Lookalike.match(host: "secure.afip.gob.ar.verificar.com")?.site == "afip.gob.ar")
    }

    @Test func realSitesAndOthersAreLeftAlone() {
        for host in [
            "paypal.com", "www.paypal.com", "accounts.google.com", "google.de", "google.com.ar", "apple.com",
            "mail.google.com", "bancogalicia.com", "online.bancogalicia.com", "afip.gob.ar", "auth.afip.gob.ar",
            "example.com", "news.ycombinator.com", "office365.com", "xn--mnchen-3ya.de", "xn--espaa-rta.es",
            "localhost", "intranet", "127.0.0.1", "10.0.0.1", "::1", "", ".", "com", "github.io",
            "galicia.es", "zoom.us", "us.zoom.us", "olive-company.com", "github.com", "someone.github.io",
            "applecart.com", "paypalfan.com", "googleblog.com", "a..b",
        ] {
            #expect(Lookalike.match(host: host) == nil, "\(host)")
        }
    }

    @Test func countrySuffixesWeDontListAreStillSuffixes() {
        // Cold review: google.com.sa read as "google" + "com" = google.com embedded.
        for host in ["google.com.sa", "www.google.com.sg", "google.com.eg", "google.com.pk", "google.co.id",
                     "amazon.com.be", "visa.com.sg", "mercadolibre.com.pa", "www.google.com.qa"] {
            #expect(Lookalike.match(host: host) == nil, "\(host)")
        }
        #expect(Lookalike.match(host: "paypa1.com.sa")?.site == "paypal.com")
        // Second review: where com./co. is an ordinary domain, the exact name still warns.
        #expect(Lookalike.match(host: "paypal.com.de")?.site == "paypal.com")
        #expect(Lookalike.match(host: "apple.co.nl")?.site == "apple.com")
        #expect(Lookalike.match(host: "www.amazon.com.be") == nil)
        #expect(Lookalike.match(host: "paypa1.com.de")?.site == "paypal.com")
        #expect(Lookalike.match(host: "paypa1.us.com")?.site == "paypal.com")
        #expect(Lookalike.match(host: "paypa1.appspot.com")?.site == "paypal.com")
        #expect(Lookalike.match(host: "paypa1.r2.dev")?.site == "paypal.com")
    }

    @Test func lookalikePiecesInLongerAddresses() {
        #expect(Lookalike.match(host: "paypa1.com.evil.xyz")?.site == "paypal.com")
        #expect(Lookalike.match(host: "xn--pple-43d.com.evil.xyz")?.site == "apple.com")
        #expect(Lookalike.match(host: "secure-paypa1.com")?.site == "paypal.com")
        #expect(Lookalike.match(host: "paypa1-login.com")?.site == "paypal.com")
        #expect(Lookalike.match(host: "login.g00gle-verify.net")?.site == "google.com")
        // Words that merely contain a name stay quiet.
        for host in ["paypal-login.com", "google-fans.org", "my-apple-pie.com", "steam-cleaning.com"] {
            #expect(Lookalike.match(host: host) == nil, "\(host)")
        }
    }

    @Test func proxiesAreJudgedByTheSiteTheyServe() {
        for host in ["en-wikipedia-org.translate.goog", "www-reddit-com.translate.goog",
                     "www-reddit-com.cdn.ampproject.org", "outlook-office-com.mcas.ms",
                     "teams-microsoft-com.mcas.ms", "outlook.office.com.mcas.ms", "my--site-com.translate.goog"] {
            #expect(Lookalike.match(host: host) == nil, "\(host)")
        }
        #expect(Lookalike.match(host: "www-paypa1-com.translate.goog")?.site == "paypal.com")
        // Unicode hosts come as one punycode label (second review).
        #expect(Lookalike.match(host: "\(ace("аpple-com")).cdn.ampproject.org")?.site == "apple.com")
        #expect(Lookalike.match(host: "\(ace("münchen-de")).translate.goog") == nil)
        #expect(Lookalike.match(host: "paypal-com-evil-xyz.translate.goog")?.site == "paypal.com")
    }

    @Test func blobPagesCountAsTheirSite() {
        #expect(Lookalike.match(url: URL(string: "blob:https://paypa1.com/1f2e3d4c")!)?.site == "paypal.com")
        #expect(Lookalike.match(url: URL(string: "https://paypa1.com/")!)?.site == "paypal.com")
        #expect(Lookalike.match(url: URL(string: "blob:https://paypal.com/1f2e3d4c")!) == nil)
        #expect(Lookalike.match(url: URL(string: "file:///Users/x/paypa1.com/index.html")!) == nil)
        #expect(Lookalike.match(url: URL(string: "about:blank")!) == nil)
    }

    @Test func textNamesBothSites() {
        let m = Lookalike.Match(name: "paypal", site: "paypal.com")
        #expect(Lookalike.title(m) == "This site’s name looks like paypal.com")
        #expect(Lookalike.detail(m, shownHost: "paypa1.com").contains("You’re on paypa1.com, which is not paypal.com."))
        let unknown = Lookalike.Match(name: "santander", site: nil)
        #expect(Lookalike.title(unknown).hasSuffix("looks like santander"))
    }

    @Test func everyKnownSiteIsReal() {
        // Each site's own address must never warn about itself.
        for site in Lookalike.sites.values {
            #expect(Lookalike.match(host: site) == nil, "\(site)")
            #expect(Lookalike.match(host: "www." + site) == nil, "www.\(site)")
            #expect(HostDisplay.wellKnownNames.contains(Lookalike.sites.first { $0.value == site }!.key), "\(site)")
        }
    }
}
