import Foundation
import Testing
@testable import BrowserCore

@Suite struct PageShareTests {
    private func shared(_ s: String) -> String? { PageShare.address(for: URL(string: s))?.absoluteString }

    @Test func onlyWebPagesAreShared() {
        #expect(shared("https://example.com/a?b=1#c") == "https://example.com/a?b=1#c")
        #expect(shared("HTTP://example.com/") == "HTTP://example.com/")
        #expect(PageShare.address(for: nil) == nil)
        #expect(shared("about:blank") == nil)
        #expect(shared("file:///Users/me/secret.html") == nil)
        #expect(shared("data:text/html,hi") == nil)
        #expect(shared("blob:https://example.com/1") == nil)
        #expect(shared("javascript:alert(1)") == nil)
        #expect(shared("https:///nohost") == nil)
    }

    @Test func trackingParametersStayBehind() {
        #expect(shared("https://news.example/story?id=7&utm_source=x&fbclid=abc#top") == "https://news.example/story?id=7&utm_source=x#top")
        #expect(shared("https://shop.example/p?gclid=1") == "https://shop.example/p")
        // A text fragment the user is pointing at goes along.
        #expect(shared("https://a.example/?msclkid=m#:~:text=hello") == "https://a.example/#:~:text=hello")
        // The site on screen is what's shared, even at a redirect-like
        // address (a page's replaceState can write one): never unwrapped.
        #expect(shared("https://www.google.com/url?q=https://dest.example/x&sa=D") == "https://www.google.com/url?q=https://dest.example/x&sa=D")
        #expect(shared("https://www.google.com/url?q=https://dest.example/x&gclid=1") == "https://www.google.com/url?q=https://dest.example/x")
    }

    @Test func credentialsNeverLeave() {
        #expect(shared("https://alice:hunter2@intranet.example/wiki?page=1") == "https://intranet.example/wiki?page=1")
        #expect(shared("https://alice@intranet.example/") == "https://intranet.example/")
        #expect(shared("https://alice:pw@intranet.example/?fbclid=x") == "https://intranet.example/")
        #expect(shared("https://:pw@intranet.example/x") == "https://intranet.example/x")
        let out = PageShare.address(for: URL(string: "http://u:p@h.example:8080/p"))
        #expect(out?.user == nil && out?.password == nil && out?.port == 8080)
    }

    @Test func saysWhenSomethingIsLeftOut() {
        #expect(PageShare.removesSomething(from: URL(string: "https://a.example/?gclid=x")))
        #expect(PageShare.removesSomething(from: URL(string: "https://u:p@a.example/")))
        #expect(!PageShare.removesSomething(from: URL(string: "https://a.example/?id=1")))
        #expect(!PageShare.removesSomething(from: URL(string: "about:blank")))
        #expect(!PageShare.removesSomething(from: nil))
    }

    private func title(_ t: String?, at page: String? = "https://news.example/a?id=1", sharing s: String = "https://news.example/a?id=1") -> String? {
        PageShare.previewTitle(t, titleURL: page.flatMap(URL.init(string:)), for: URL(string: s))
    }

    @Test func previewTitleIsThePagesTitleCleaned() {
        #expect(title("Big story") == "Big story")
        // Bidi overrides, invisibles and line breaks don't survive.
        #expect(title("Invoice \u{202E}fdp.app") == "Invoice fdp.app")
        #expect(title("A\u{200B}B\nC") == "AB C")
        // Capped.
        let long = String(repeating: "x", count: 500)
        #expect(title(long)?.count == PageShare.previewTitleLength)
        // The title of the same page with tracking IDs added still counts.
        #expect(title("Big story", at: "https://news.example/a?id=1&fbclid=z") == "Big story")
    }

    @Test func previewTitleFallsBackToTheSite() {
        #expect(title(nil) == "news.example")
        #expect(title("   ") == "news.example")
        #expect(title("\u{200B}\u{200E}") == "news.example")
        #expect(title("Story", sharing: "https://www.news.example/") == "www.news.example")
        // The title belongs to another address (a load in flight): not used.
        #expect(title("Other page", at: "https://other.example/") == "news.example")
        #expect(title("Other page", at: nil) == "news.example")
        // Punycode host shown in Unicode when safe, as in the address bar.
        #expect(title(nil, at: nil, sharing: "https://xn--espaa-rta.es/") == "españa.es")
        // A lookalike stays in its ASCII form, as in the address bar.
        #expect(title(nil, at: nil, sharing: "https://xn--pple-43d.com/") == "xn--pple-43d.com")
        // Nothing to share: no title either.
        #expect(PageShare.previewTitle("x", titleURL: URL(string: "about:blank"), for: URL(string: "about:blank")) == nil)
        #expect(PageShare.previewTitle("x", titleURL: nil, for: nil) == nil)
    }
}
