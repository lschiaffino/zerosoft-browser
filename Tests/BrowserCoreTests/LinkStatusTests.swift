import Foundation
import Testing
@testable import BrowserCore

@Suite struct LinkStatusTests {
    private func line(_ s: String, _ keys: LinkStatus.Keys = .init(), switchToNewTabs: Bool = false) -> LinkStatus.Line {
        LinkStatus.line(for: URL(string: s)!, keys: keys, switchToNewTabs: switchToNewTabs)
    }

    @Test func webHostFirstRestAfter() {
        let l = line("https://www.example.com/a/b?q=1#top")
        #expect(l.lead == "")
        #expect(l.host == "www.example.com")
        #expect(l.rest == "/a/b?q=1#top")
        #expect(l.warning == nil && l.action == nil)
        #expect(line("https://example.com/").rest == "")
        #expect(line("https://example.com").rest == "")
        #expect(line("https://EXAMPLE.com/").host == "example.com")
    }

    @Test func insecureAndPorts() {
        let l = line("http://example.com:8080/x")
        #expect(l.lead == "http://")
        #expect(l.host == "example.com:8080")
        #expect(line("https://example.com:443/").host == "example.com")
        #expect(line("http://example.com:80/").host == "example.com")
        #expect(line("https://example.com:80/").host == "example.com:80")
        #expect(line("http://[::1]:8841/p").host == "[::1]:8841")
    }

    @Test func userInfoNeverShown() {
        let l = line("https://paypal.com:secret@evil.example/login")
        #expect(l.host == "evil.example")
        #expect(!l.text.contains("paypal"))
        #expect(!l.text.contains("secret"))
        #expect(!line("https://a@b.example/").text.contains("a@"))
    }

    @Test func idnAndLookalikes() {
        #expect(line("https://xn--mnchen-3ya.de/").host == "münchen.de")
        // Cyrillic "а" in apple: shown in its xn-- form, with a warning.
        let l = line("https://xn--pple-43d.com/signin")
        #expect(l.host == "xn--pple-43d.com")
        #expect(l.warning == "looks like apple.com")
        #expect(line("https://apple.com/").warning == nil)
    }

    @Test func pathStaysEncodedAndCapped() {
        // A right-to-left override in the path can't reorder what is read.
        let l = line("https://example.com/%E2%80%AEfdp.exe")
        #expect(l.rest == "/%E2%80%AEfdp.exe")
        let long = line("https://example.com/" + String(repeating: "a", count: 1000))
        #expect(long.rest.count == LinkStatus.maxRest + 1)
        #expect(long.rest.hasSuffix("…"))
        #expect(long.host == "example.com") // the host is never cut
    }

    @Test func capReplacesControlAndFormatCharacters() {
        #expect(LinkStatus.cap("a\u{202E}b\u{200B}c\nd", 10) == "a\u{FFFD}b\u{FFFD}c\u{FFFD}d")
        #expect(LinkStatus.cap("abcdef", 3) == "abc…")
        #expect(LinkStatus.cap("abc", 3) == "abc")
    }

    @Test func schemesThatDontOpenAPage() {
        let js = line("javascript:alert(document.cookie)")
        #expect(js.text == "Runs a script on this page")
        #expect(line("javascript:void(0)", .init(command: true)).action == nil)
        #expect(line("data:text/html;base64,PGgxPmhpPC9oMT4=").text == "Opens data embedded in the page")
        #expect(line("mailto:someone@example.com?subject=Hi").text == "Email to someone@example.com?subject=Hi")
        #expect(line("tel:+5491100000000").text == "Call +5491100000000")
        #expect(line("zoommtg://zoom.us/join?confno=1").text == "Opens another app (zoommtg:): //zoom.us/join?confno=1")
        let blob = line("blob:https://site.example/6f1c-11")
        #expect(blob.lead == "Opens data made by " && blob.host == "site.example")
        #expect(line("file:///Users/me/page.html").text == "File: /Users/me/page.html")
        #expect(line("about:blank").text == "about:blank")
    }

    @Test func longHostKeepsItsEnd() {
        let host = String(repeating: "a", count: 300) + ".evil.example"
        #expect(LinkStatus.shownHost(host, port: nil).hasSuffix(".evil.example"))
        #expect(LinkStatus.shownHost(host, port: nil).hasPrefix("…"))
        #expect(LinkStatus.shownHost(host, port: nil).count == LinkStatus.maxHost + 1)
    }

    @Test func restWithoutURLComponents() {
        #expect(LinkStatus.afterAuthority("https://a.example/p|q?x=^#f") == "/p|q?x=^#f")
        #expect(LinkStatus.afterAuthority("https://a.example") == "")
        #expect(LinkStatus.afterAuthority("https://a.example/") == "")
        #expect(LinkStatus.afterAuthority("https://a.example?q") == "?q")
    }

    @Test func blobNamesItsMakerWithWarning() {
        let l = line("blob:https://xn--pple-43d.com:8443/6f1c")
        #expect(l.host == "xn--pple-43d.com:8443")
        #expect(l.warning == "looks like apple.com")
    }

    @Test func hintsOnlyWhereAClickDoesThem() {
        // Only http(s) links open in a new tab with the keys (LinkClick.canOpenInNewTab).
        for s in ["data:text/plain,hi", "blob:https://a.example/1", "file:///tmp/x", "about:blank", "mailto:a@b.example"] {
            #expect(line(s, .init(command: true)).action == nil)
            #expect(line(s, .init(option: true)).action == nil)
        }
    }

    @Test func heldKeys() {
        #expect(line("https://example.com/", .init(command: true)).action == "Open in a new tab: ")
        #expect(line("https://example.com/", .init(command: true, shift: true)).action == "Open in a new tab and show it: ")
        #expect(line("https://example.com/", .init(command: true), switchToNewTabs: true).action == "Open in a new tab and show it: ")
        #expect(line("https://example.com/", .init(command: true, shift: true), switchToNewTabs: true).action == "Open in a new tab: ")
        #expect(line("https://example.com/", .init(option: true)).action == "Download: ")
        #expect(line("https://example.com/", .init(command: true, control: true)).action == nil)
        #expect(line("https://example.com/", .init(shift: true)).action == nil)
        #expect(line("https://example.com/f.zip", .init(command: true)).text == "Open in a new tab: example.com/f.zip")
        // Only web addresses download with ⌥.
        #expect(line("file:///tmp/x", .init(option: true)).action == nil)
    }

    /// A pinned tab opens another site's link in a new tab in front
    /// (TabPinning.linkOpensNewTab): the bubble says so, only then.
    @Test func pinnedTabNamesTheNewTab() {
        func pinned(_ target: String, at page: String? = "https://mail.example.com/inbox",
                    _ keys: LinkStatus.Keys = .init()) -> String? {
            LinkStatus.line(for: URL(string: target)!, keys: keys, pinnedAt: page.map { URL(string: $0)! }).action
        }
        #expect(pinned("https://news.example.org/a") == "Open in a new tab and show it: ")
        #expect(pinned("http://evil.example/x") == "Open in a new tab and show it: ")
        // The same site (www. ignored, as the click rule) stays in the tab.
        #expect(pinned("https://mail.example.com/other") == nil)
        #expect(pinned("https://www.mail.example.com/") == nil)
        // Not pinned, or a frame's link (the caller passes nil): as usual.
        #expect(pinned("https://news.example.org/a", at: nil) == nil)
        // A pinned tab on a non-web page has no site to keep.
        #expect(pinned("https://news.example.org/a", at: "file:///tmp/x.html") == nil)
        // Held keys win: the pinned rule only applies to a plain click.
        #expect(pinned("https://news.example.org/a", .init(command: true)) == "Open in a new tab: ")
        #expect(pinned("https://news.example.org/a", .init(option: true)) == "Download: ")
        #expect(pinned("https://news.example.org/a", .init(shift: true)) == nil)
        // Non-web links keep their own description.
        #expect(LinkStatus.line(for: URL(string: "mailto:a@example.org")!, pinnedAt: URL(string: "https://mail.example.com/")!).action == nil)
    }
}
