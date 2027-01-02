import Foundation
import Testing
@testable import BrowserCore

@Suite struct SelectionSearchTests {
    private func item(_ s: String?) -> SelectionSearch.Item? { SelectionSearch.item(for: s) }

    @Test func textSearchesOurEngineAndShowsTheQuery() {
        let s = item("flights to rome")
        #expect(s?.kind == .search && s?.url.host == "duckduckgo.com")
        #expect(s?.title == "Search DuckDuckGo for “flights to rome”")
        #expect(s?.toolTip == nil)
        let q = URLComponents(url: s!.url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "q" }?.value
        #expect(q == "flights to rome")
    }

    @Test func longQueriesShowTheirStartAndTheWholeInTheToolTip() {
        let s = item("the quick brown fox jumps over the lazy dog again")
        #expect(s?.title.hasSuffix("…”") == true)
        #expect(s?.toolTip == "the quick brown fox jumps over the lazy dog again")
    }

    @Test func addressesGoAndNameTheSite() {
        let a = item(" example.com/a?b=1 ")
        #expect(a?.kind == .go && a?.url.absoluteString == "https://example.com/a?b=1")
        #expect(a?.title == "Go to example.com")
        // user:password@ never shows: the title names the real site.
        #expect(item("https://paypal.com@evil.example/login")?.title == "Go to evil.example")
        #expect(item("https://xn--pple-43d.com/")?.title == "Go to xn--pple-43d.com (⚠︎ looks like apple.com)")
        #expect(item("http://127.0.0.1:8820/x")?.title == "Go to 127.0.0.1:8820")
        // The whole address in the tool tip (a path the page hid in the
        // selection shows), never its user:password@ part.
        #expect(item("bank.example/transfer?to=x")?.toolTip == "https://bank.example/transfer?to=x")
        #expect(item("https://me:pw@bank.example/a")?.toolTip == "https://bank.example/a")
    }

    @Test func lookalikeSitesAreNamed() {
        #expect(item("paypa1.com")?.title == "Go to paypa1.com (⚠︎ looks like paypal.com)")
        #expect(item("www.paypal.com")?.title == "Go to www.paypal.com")
    }

    @Test func selectionIsCleanedLikeAPaste() {
        // Bidi controls and zero-width characters a page slips into the selection.
        #expect(item("abc\u{202E}moc.evil\u{202C} def")?.text == "abcmoc.evil def")
        #expect(item("one\u{200B}two")?.text == "onetwo")
        // Lines become spaces; a wrapped address joins back.
        #expect(item("flights\nto\trome")?.text == "flights to rome")
        #expect(item("https://example.com/a/\nb")?.url.absoluteString == "https://example.com/a/b")
        // An address over a password stays two words: a search, not a lookup.
        #expect(item("example.com\nhunter2")?.kind == .search)
    }

    @Test func scriptsAndLocalAddressesGetNoItem() {
        for s in ["javascript:alert(1)", "JaVa\u{200D}Script:alert(1)", "data:text/html,<b>x", "file:///etc/passwd",
                  "vbscript:x", "blob:https://e.com/1", "about:blank", "", "   ", "\u{200B}\u{202E}", nil] {
            #expect(item(s) == nil, "\(String(describing: s))")
        }
    }

    @Test func longSelectionsAreCutAtAWord() {
        let words = Array(repeating: "lorem", count: 100).joined(separator: " ") // 599 chars
        let s = item(words)
        #expect(s?.kind == .search)
        #expect((s?.text.count ?? 0) <= PasteAndGo.maxSearch && (s?.text.count ?? 0) >= PasteAndGo.maxSearch * 4 / 5)
        #expect(s?.text.hasSuffix("lorem") == true)
        let blob = String(repeating: "x", count: 500)
        #expect(item(blob)?.text.count == PasteAndGo.maxSearch)
        #expect(item(String(repeating: "a ", count: SelectionSearch.maxSelection)) == nil)
    }
}
