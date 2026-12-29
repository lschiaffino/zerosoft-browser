import Foundation
import Testing
@testable import BrowserCore

@Suite struct URLUserInfoTests {
    private func u(_ s: String) -> URL { URL(string: s)! }

    @Test func detectsUserInfo() {
        #expect(URLUserInfo.has(u("https://paypal.com@evil.com/")))
        #expect(URLUserInfo.has(u("https://user:pw@evil.com/")))
        #expect(URLUserInfo.has(u("https://user:@evil.com/")))
        #expect(URLUserInfo.has(u("https://@evil.com/")))
        #expect(URLUserInfo.has(u("http://a@[::1]:8080/x")))
        #expect(!URLUserInfo.has(u("https://evil.com/a@b")))
        #expect(!URLUserInfo.has(u("https://evil.com/?q=a@b#c@d")))
        #expect(!URLUserInfo.has(nil))
    }

    @Test func displayDropsUserInfoOnly() {
        #expect(URLUserInfo.displayString(u("https://paypal.com@evil.com/login?x=1#f")) == "https://evil.com/login?x=1#f")
        #expect(URLUserInfo.displayString(u("https://user:secret@evil.com:8443/p")) == "https://evil.com:8443/p")
        #expect(URLUserInfo.displayString(u("https://@evil.com/")) == "https://evil.com/")
        #expect(URLUserInfo.displayString(u("http://a@[::1]:8080/x")) == "http://[::1]:8080/x")
        #expect(!URLUserInfo.displayString(u("https://paypal%2Ecom:pw@evil.com/")).contains("paypal"))
        // Nothing to strip: unchanged, including an @ in the path or query.
        #expect(URLUserInfo.displayString(u("https://evil.com/a@b?c=d@e")) == "https://evil.com/a@b?c=d@e")
    }

    @Test func asksForEveryNewUserInfoAddress() {
        let t = u("https://paypal.com@evil.com/")
        #expect(URLUserInfo.needsConfirmation(to: t, from: nil))
        #expect(URLUserInfo.needsConfirmation(to: t, from: u("https://evil.com/")))
        #expect(URLUserInfo.needsConfirmation(to: t, from: u("https://news.example/")))
        // Another user name or password on the same site asks again.
        #expect(URLUserInfo.needsConfirmation(to: t, from: u("https://bank.com@evil.com/")))
        #expect(URLUserInfo.needsConfirmation(to: u("https://a:1@h.test/"), from: u("https://a:2@h.test/")))
        // Same user info on another site, port or scheme asks.
        #expect(URLUserInfo.needsConfirmation(to: t, from: u("https://paypal.com@other.com/")))
        #expect(URLUserInfo.needsConfirmation(to: u("https://a@h.test:8443/"), from: u("https://a@h.test/")))
        #expect(URLUserInfo.needsConfirmation(to: u("https://a@h.test/"), from: u("http://a@h.test/")))
    }

    @Test func sameSiteSameUserInfoDoesNotAsk() {
        // An intranet page's relative links keep its user info.
        #expect(!URLUserInfo.needsConfirmation(to: u("http://me:pw@intranet.test/b"), from: u("http://me:pw@intranet.test/a")))
        #expect(!URLUserInfo.needsConfirmation(to: u("https://me@H.test:443/b"), from: u("https://me@h.test/a")))
    }

    @Test func plainAddressesNeverAsk() {
        #expect(!URLUserInfo.needsConfirmation(to: u("https://evil.com/"), from: nil))
        #expect(!URLUserInfo.needsConfirmation(to: u("https://evil.com/a@b"), from: u("https://x@evil.com/")))
        #expect(!URLUserInfo.needsConfirmation(to: u("about:blank"), from: nil))
    }

    @Test func userNameIsDecodedCleanedAndCapped() {
        #expect(URLUserInfo.userName(of: u("https://paypal%2Ecom@evil.com/")) == "paypal.com")
        #expect(URLUserInfo.userName(of: u("https://user:secret@evil.com/")) == "user")
        // Right-to-left override and zero-width space are removed.
        #expect(URLUserInfo.userName(of: u("https://pay%E2%80%AEpal%E2%80%8B.com@evil.com/")) == "paypal.com")
        #expect(URLUserInfo.userName(of: u("https://%0Aa%0D@evil.com/")) == "a")
        let long = String(repeating: "a", count: 300)
        let name = URLUserInfo.userName(of: u("https://\(long)@evil.com/"))
        #expect(name.count == URLUserInfo.maxUserNameLength + 1 && name.hasSuffix("…"))
        // Combining marks count one by one: "a" with 500 of them is capped too.
        let zalgo = "a" + String(repeating: "%CC%81", count: 500)
        let capped = URLUserInfo.userName(of: u("https://\(zalgo)@evil.com/"))
        #expect(capped.unicodeScalars.count == URLUserInfo.maxUserNameLength + 1)
    }

    @Test func questionNamesTheRealSiteNeverThePassword() {
        let q = URLUserInfo.question(for: u("https://paypal.com:hunter2@evil.com/login"))
        #expect(q.title == "This address opens evil.com")
        #expect(q.detail.contains("“paypal.com”") && q.detail.contains("evil.com"))
        #expect(!q.title.contains("hunter2") && !q.detail.contains("hunter2"))
        #expect(URLUserInfo.question(for: u("http://a@[::1]:8080/")).title == "This address opens [::1]")
        #expect(URLUserInfo.displayHost(u("https://a@evil.com/")) == "evil.com")
        let bare = URLUserInfo.question(for: u("https://@evil.com/"))
        #expect(bare.title == "This address opens evil.com" && !bare.detail.contains("(“"))
    }
}
