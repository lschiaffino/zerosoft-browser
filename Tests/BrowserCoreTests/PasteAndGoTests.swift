import Foundation
import Testing
@testable import BrowserCore

@Suite struct PasteAndGoTests {
    private func item(_ s: String?) -> PasteAndGo.Item? { PasteAndGo.item(for: s) }

    @Test func addressesGoAndNameTheSite() {
        let a = item("https://example.com/a?b=1")
        #expect(a?.kind == .go && a?.url.absoluteString == "https://example.com/a?b=1")
        #expect(a?.title == "Paste and Go to example.com")
        #expect(item("news.example/story")?.url.absoluteString == "https://news.example/story")
        #expect(item("  WWW.Example.COM  ")?.title == "Paste and Go to www.example.com")
        // user:password@ never shows: the title names the real site.
        #expect(item("https://paypal.com@evil.example/login")?.title == "Paste and Go to evil.example")
        // International names as the address bar shows them; lookalikes stay xn--.
        #expect(item("https://xn--mnchen-3ya.de/")?.title == "Paste and Go to münchen.de")
        #expect(item("https://xn--pple-43d.com/")?.title == "Paste and Go to xn--pple-43d.com")
    }

    @Test func longHostsKeepTheirEnd() {
        let host = String(repeating: "paypal-login-", count: 8) + "evil.example"
        let t = item("https://\(host)/")?.title ?? ""
        #expect(t.hasSuffix("evil.example") && t.contains("…"))
        #expect(t.count <= "Paste and Go to ".count + PasteAndGo.maxHost)
    }

    @Test func textSearchesAndShowsTheQuery() {
        let s = item("flights to rome")
        #expect(s?.kind == .search && s?.url.host == "duckduckgo.com")
        #expect(s?.title == "Paste and Search for “flights to rome”")
        let long = item("the quick brown fox jumps over the lazy dog again and again")
        #expect(long?.title == "Paste and Search for “the quick brown fox jumps ove…”")
        #expect(long?.text == "the quick brown fox jumps over the lazy dog again and again")
        // A single word without a dot is a search, as on Return.
        #expect(item("hunter2")?.kind == .search)
    }

    @Test func scriptsAndLocalAddressesGetNoItem() {
        #expect(item("javascript:alert(document.cookie)") == nil)
        #expect(item("  JavaScript:alert(1)") == nil)
        #expect(item("java\u{200B}script:alert(1)") == nil)
        #expect(item("java\nscript:alert(1)") == nil)
        #expect(item("java\tscript:alert(1)") == nil)
        #expect(item("vbscript:msgbox(1)") == nil)
        #expect(item("data:text/html,<script>alert(1)</script>") == nil)
        #expect(item("file:///etc/passwd") == nil)
        #expect(item("blob:https://example.com/1") == nil)
        #expect(item("about:blank") == nil)
        // Text that merely mentions a scheme is a search.
        #expect(item("how to use javascript: tips")?.kind == .search)
    }

    @Test func emptyHugeOrInvisibleGetNoItem() {
        #expect(item(nil) == nil)
        #expect(item("") == nil)
        #expect(item("  \n\t ") == nil)
        #expect(item("\u{200B}\u{200B}\u{FEFF}") == nil)
        #expect(item(String(repeating: "a", count: PasteAndGo.maxClipboard + 1)) == nil)
        #expect(item(String(repeating: "a", count: PasteAndGo.maxSearch))?.kind == .search)
        #expect(item(String(repeating: "a", count: PasteAndGo.maxSearch + 1)) == nil)
        // A long address is still fine: the cap is for searches.
        #expect(item("https://example.com/" + String(repeating: "p", count: 2000))?.kind == .go)
    }

    @Test func linesAndInvisibleCharactersAreCleaned() {
        // An address wrapped by a mail client is joined back.
        let wrapped = item("https://example.com/a/very/long/\npath?x=1")
        #expect(wrapped?.kind == .go && wrapped?.url.absoluteString == "https://example.com/a/very/long/path?x=1")
        // Other line breaks become spaces.
        #expect(item("first line\r\nsecond line")?.text == "first line second line")
        #expect(item("many     spaces\there")?.text == "many spaces here")
        // Zero-width and bidi characters are removed, so what's shown is what opens.
        #expect(item("exa\u{200B}mple.com")?.url.host == "example.com")
        #expect(item("\u{202E}moc.elpmaxe")?.text == "moc.elpmaxe")
        #expect(item("pay\u{00AD}pal.com")?.title == "Paste and Go to paypal.com")
    }

    @Test func reviewCases() {
        // Joiners inside the scheme word don't let it through.
        #expect(item("java\u{200D}script:alert(1)") == nil)
        #expect(item("java\u{200C}script:alert(1)") == nil)
        #expect(item("java\u{FE0F}script:alert(1)") == nil)
        #expect(item("j a v a s c r i p t:alert(1)") == nil)
        // A site name over a password is two words, not example.comhunter2.
        let two = item("example.com\nhunter2")
        #expect(two?.kind == .search && two?.text == "example.com hunter2")
        // Ports other than the scheme's own, and IPv6, as the bar shows them.
        #expect(item("http://bank.example:8080/")?.title == "Paste and Go to bank.example:8080")
        #expect(item("https://bank.example:443/")?.title == "Paste and Go to bank.example")
        #expect(item("http://[::1]:8080/")?.title == "Paste and Go to [::1]:8080")
        // A long name is cut at a dot, keeping whole labels.
        let t = item("https://" + String(repeating: "a", count: 50) + ".bank-of-america-secure-online-login.com/")?.title ?? ""
        #expect(t == "Paste and Go to …bank-of-america-secure-online-login.com")
        // A document is not a query; a short one shows whole in the tool tip.
        #expect(item(String(repeating: "word ", count: 70)) == nil)
        #expect(item("the quick brown fox jumps over the lazy dog")?.toolTip == "the quick brown fox jumps over the lazy dog")
        #expect(item("flights to rome")?.toolTip == nil)
        #expect(item("example.com")?.toolTip == nil)
    }

    @Test func omniboxStillDecidesLikeReturn() {
        #expect(Omnibox.address("example.com")?.absoluteString == "https://example.com")
        #expect(Omnibox.address("two words.com") == nil)
        #expect(Omnibox.address("hello") == nil)
        #expect(Omnibox.url(for: "hello")?.host == "duckduckgo.com")
        #expect(Omnibox.url(for: "   ") == nil)
    }
}
