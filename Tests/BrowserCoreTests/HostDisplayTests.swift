import Foundation
import Testing
@testable import BrowserCore

@Suite struct HostDisplayTests {
    private func ace(_ label: String) -> String { Punycode.encodeLabel(label)! }

    @Test func punycodeVectors() {
        let pairs = [
            ("münchen", "xn--mnchen-3ya"), ("españa", "xn--espaa-rta"), ("bücher", "xn--bcher-kva"),
            ("日本語", "xn--wgv71a119e"), ("пример", "xn--e1afmkfd"), ("рф", "xn--p1ai"),
            ("παράδειγμα", "xn--hxajbheg2az3al"), ("3年b組金八先生", "xn--3b-ww4c5e180e575a65lsy2b"),
        ]
        for (u, a) in pairs {
            #expect(Punycode.encodeLabel(u) == a, "\(u)")
            #expect(Punycode.decodeLabel(a) == u, "\(a)")
            #expect(Punycode.decodeLabel(a.uppercased()) == u, "\(a) uppercase")
        }
        #expect(Punycode.encodeLabel("plain") == "plain")
    }

    @Test func punycodeRejectsJunk() {
        #expect(Punycode.decodeLabel("xn--") == nil)
        #expect(Punycode.decodeLabel("xn--abc-") == nil) // ASCII only
        #expect(Punycode.decodeLabel("xn--zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz") == nil) // overflow
        #expect(Punycode.decodeLabel("xn--a-") == nil)
        #expect(Punycode.decodeLabel("xn--mnchen-3y") == nil) // truncated
        #expect(Punycode.decodeLabel("xn--ü") == nil)
        #expect(Punycode.decodeLabel("example") == nil)
        #expect(Punycode.decodeLabel("xn--" + String(repeating: "a", count: 70)) == nil)
    }

    @Test func showsSafeNamesInUnicode() {
        #expect(HostDisplay.displayHost("xn--mnchen-3ya.de") == "münchen.de")
        #expect(HostDisplay.displayHost("www.xn--espaa-rta.es") == "www.españa.es")
        #expect(HostDisplay.displayHost("xn--wgv71a119e.jp") == "日本語.jp")
        #expect(HostDisplay.displayHost("xn--e1afmkfd.xn--p1ai") == "пример.рф")
        #expect(HostDisplay.displayHost("xn--hxajbheg2az3al.gr") == "παράδειγμα.gr")
        #expect(HostDisplay.displayHost("\(ace("ñandú")).com.ar") == "ñandú.com.ar")
        // Latin with Japanese, as in many brand names.
        #expect(HostDisplay.displayHost("\(ace("abcカタカナ")).jp") == "abcカタカナ.jp")
        #expect(HostDisplay.displayHost("\(ace("ラーメン")).jp") == "ラーメン.jp")
        #expect(HostDisplay.displayHost("\(ace("한국어")).kr") == "한국어.kr")
        // Plain ASCII and IP addresses are left alone.
        #expect(HostDisplay.displayHost("example.com") == "example.com")
        #expect(HostDisplay.displayHost("127.0.0.1") == "127.0.0.1")
        #expect(HostDisplay.displayHost("::1") == "::1")
    }

    @Test func keepsSpoofsInPunycode() {
        // Latin with a Cyrillic "а".
        #expect(HostDisplay.displayHost("xn--pple-43d.com") == "xn--pple-43d.com")
        // All Cyrillic letters that read as "apple", under .com.
        let cyrApple = ace("аррӏе")
        #expect(HostDisplay.displayHost("\(cyrApple).com") == "\(cyrApple).com")
        // Under .ru it's a Cyrillic name, but it still spells a well-known site.
        #expect(HostDisplay.displayHost("\(cyrApple).ru") == "\(cyrApple).ru")
        // A Cyrillic word that doesn't look Latin, under .com: fine.
        #expect(HostDisplay.displayHost("xn--e1afmkfd.com") == "пример.com")
        // Cyrillic lookalikes under .ru that spell no known site: fine there.
        #expect(HostDisplay.displayHost("\(ace("сок")).ru") == "сок.ru")
        #expect(HostDisplay.displayHost("\(ace("сок")).com") == "\(ace("сок")).com")
        // Greek omicrons.
        let greek = ace("οοο")
        #expect(HostDisplay.displayHost("\(greek).com") == "\(greek).com")
        // Accented or dotless lookalikes of well-known names.
        for fake in ["googlé", "paypál", "mercadolíbre", "gıthub", "аmazon", "steаm"] {
            let host = "\(ace(fake)).com"
            #expect(HostDisplay.displayHost(host) == host, "\(fake)")
        }
        // Lookalike in a subdomain label counts too.
        let sub = "\(ace("pаypal")).example.com"
        #expect(HostDisplay.displayHost(sub) == sub)
        // Cyrillic ө reads as a Latin o at address-bar size.
        let oe = "\(ace("сөөк")).com"
        #expect(HostDisplay.displayHost(oe) == oe)
        // Long-vowel mark with Latin alone isn't Japanese: stays.
        let mark = "\(ace("abcー")).com"
        #expect(HostDisplay.displayHost(mark) == mark)
    }

    /// Cases found by the cold review of this change.
    @Test func reviewSpoofsStayPunycode() {
        let cases = [
            "paypal\u{3164}", "銀行\u{FE00}", "paypa\u{3163}", "paypa\u{3127}", "paypa\u{4E28}", "g\u{3147}\u{3147}gle",
            "paypa\u{0661}", "g\u{0966}\u{0966}gle", "1\u{0301}", "\u{0475}\u{0456}\u{0455}\u{0430}", "g\u{1D0F}\u{1D0F}gle",
            "\u{A731}team", "\u{0661}\u{0662}", "銀\u{0301}",
        ]
        for label in cases {
            let host = "\(ace(label)).com"
            #expect(HostDisplay.displayHost(host) == host, "\(label.unicodeScalars.map { String($0.value, radix: 16) })")
        }
        // Arabic-Indic digits in an Arabic name stay fine.
        let arabic = "\(ace("مثال\u{0661}\u{0662}")).xn--mgbaam7a8h"
        #expect(HostDisplay.displayHost(arabic) != arabic)
        // Hindi with a vowel sign and a Devanagari digit stays fine.
        let hindi = "\(ace("उदाहरण१")).in"
        #expect(HostDisplay.displayHost(hindi) == "उदाहरण१.in")
        // Latin with ordinary katakana (ン, ガ) is a brand name, not a spoof.
        #expect(HostDisplay.displayHost("\(ace("lineマンガ")).jp") == "lineマンガ.jp")
        #expect(HostDisplay.displayHost("\(ace("nttデータセンター")).jp") == "nttデータセンター.jp")
        // But a lookalike right next to Latin, or alone with Latin, stays.
        for spoof in ["\u{3145}pple", "app\u{4EBA}e", "goo\u{30CB}gle"] {
            let host = "\(ace(spoof)).com"
            #expect(HostDisplay.displayHost(host) == host, "\(spoof)")
        }
        // Azerbaijani ə and West African ɛ ɔ are letters.
        #expect(HostDisplay.displayHost("\(ace("xəbər")).az") == "xəbər.az")
        #expect(HostDisplay.displayHost("\(ace("ɔdɛ")).gh") == "ɔdɛ.gh")
        // A raw Unicode label next to an xn-- one skips no checks.
        #expect(HostDisplay.displayHost("pаypal.xn--mnchen-3ya.de") == "pаypal.xn--mnchen-3ya.de")
        // Kelvin sign K lowercases to k: not a valid ACE label.
        #expect(Punycode.decodeLabel("xn--mnchen-3ya\u{212A}") == nil)
    }

    /// The user-name sheet names the real site the same way as the bar.
    @Test func userInfoSheetUsesTheShownName() {
        let safe = URL(string: "https://paypal.com@xn--mnchen-3ya.de/")!
        #expect(URLUserInfo.question(for: safe).title == "This address opens münchen.de")
        let spoof = URL(string: "https://bank@xn--pple-43d.com/")!
        #expect(URLUserInfo.question(for: spoof).title == "This address opens xn--pple-43d.com")
    }

    @Test func keepsOddCharactersInPunycode() {
        for bad in ["paypal⁄login", "a\u{0335}bc-ñ", "ñ\u{200D}a", "ab\u{02BB}ñ", "ñ٣1", "ǃñ", "ñ・a", "Ñandu"] {
            guard let a = Punycode.encodeLabel(bad) else { continue }
            let host = "\(a).com"
            #expect(HostDisplay.displayHost(host) == host, "\(bad.unicodeScalars.map { String($0.value, radix: 16) })")
        }
        // Not NFC: n + combining tilde instead of ñ.
        let nfd = ace("n\u{0303}andu")
        #expect(HostDisplay.displayHost("\(nfd).com") == "\(nfd).com")
        // One bad label keeps the whole host in punycode.
        let mixed = "xn--mnchen-3ya.xn--pple-43d.com"
        #expect(HostDisplay.displayHost(mixed) == mixed)
        // A label that isn't valid punycode keeps it too.
        #expect(HostDisplay.displayHost("xn--mnchen-3ya.xn--zz.de") == "xn--mnchen-3ya.xn--zz.de")
    }

    @Test func skeletonFoldsLookalikes() {
        #expect(HostDisplay.skeleton("gооglé") == "google")
        #expect(HostDisplay.skeleton("pаypа1") == "paypal")
        #expect(HostDisplay.skeleton("ŀinkedın") == "linkedin")
    }

    @Test func displayStringReplacesOnlyTheHost() {
        let url = URL(string: "https://user:pw@xn--mnchen-3ya.de:8080/xn--a?q=xn--mnchen-3ya#f")!
        #expect(HostDisplay.displayString(url) == "https://münchen.de:8080/xn--a?q=xn--mnchen-3ya#f")
        let spoof = URL(string: "https://xn--pple-43d.com/login")!
        #expect(HostDisplay.displayString(spoof) == "https://xn--pple-43d.com/login")
        let plain = URL(string: "https://paypal.com@evil.com/")!
        #expect(HostDisplay.displayString(plain) == "https://evil.com/")
    }

    /// Foundation's parse of a typed Unicode address, which the omnibox
    /// relies on (WebKit then loads the punycode host).
    @Test func foundationParsesTypedUnicodeHosts() {
        let u = URL(string: "https://españa.es/a")
        #expect(u?.host == "xn--espaa-rta.es")
        #expect(u.map(HostDisplay.displayString) == "https://españa.es/a")
    }
}
