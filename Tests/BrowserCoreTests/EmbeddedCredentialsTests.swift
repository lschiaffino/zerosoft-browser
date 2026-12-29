import Foundation
import Testing
@testable import BrowserCore

@Suite struct EmbeddedCredentialsTests {
    /// WebKit's url-filter is matched against the whole address, case-insensitively.
    func matches(_ url: String) -> Bool {
        let re = try! NSRegularExpression(pattern: EmbeddedCredentials.urlFilter, options: [.caseInsensitive])
        return re.firstMatch(in: url, range: NSRange(url.startIndex..., in: url)) != nil
    }

    @Test func blocksAUserNameOrPasswordInTheAddress() {
        for url in [
            "https://x@tracker.com/t.js",                 // a user name in front of a blocked host
            "https://user:pw@tracker.com/t.js",
            "https://cdn.example.com:x@tracker.com/",      // an exception's host as the user name
            "https://cdn.example.com@tracker.com/p?q=1",
            "http://u@127.0.0.1:8080/cred.js",
            "wss://a:b@socket.tracker.com/feed",
            "https://@tracker.com/",                       // empty user name
            "https://a@b@tracker.com/",                    // an unescaped @ in the user name
            "HTTPS://X@TRACKER.COM/",
        ] {
            #expect(matches(url), "\(url)")
        }
    }

    @Test func leavesOrdinaryAddressesAlone() {
        for url in [
            "https://example.com/",
            "https://example.com/path/@user",              // @ in the path
            "https://example.com/?email=a@b.com",          // in the query (after the path's /)
            "https://example.com/#a@b",
            "https://example.com:8443/a@b",
            "https://user%40mail.com.example.com/",         // no @, an escaped one
            "mailto:a@b.com",
            "data:text/plain,a@b",
            "blob:https://example.com/uuid",               // (a blob: with a user name has no "//" after its first colon either)
            "about:blank",
        ] {
            #expect(!matches(url), "\(url)")
        }
    }

    @Test func subresourcesAndFramesNotPages() throws {
        let rules = EmbeddedCredentials.rules
        #expect(rules.count == 4)
        let triggers = try rules.map { try #require($0["trigger"] as? [String: Any]) }
        for (rule, trigger) in zip(rules, triggers) {
            #expect((rule["action"] as? [String: String])?["type"] == "block")
            #expect(trigger["url-filter"] as? String == EmbeddedCredentials.urlFilter)
            #expect(trigger["if-domain"] == nil && trigger["unless-domain"] == nil, "on every site")
            switch trigger["load-type"] as? [String] {
            case ["third-party"]?:
                #expect(trigger["unless-top-url"] == nil && trigger["if-top-url"] == nil,
                        "other sites' loads always: a page can send itself to a user@ address of its own")
            case ["first-party"]?:
                #expect(trigger["unless-top-url"] as? [String] == [EmbeddedCredentials.urlFilter],
                        "the page's own site, except on a page whose address has them (its relative addresses inherit them)")
            default:
                Issue.record("load-type must be first- or third-party: \(String(describing: trigger["load-type"]))")
            }
        }
        // Both load types for each kind of load.
        for t in triggers[0...1] {
            #expect(Set(t["resource-type"] as? [String] ?? []) == ["font", "image", "media", "raw", "script", "style-sheet", "svg-document"])
            #expect(t["load-context"] == nil)
        }
        for t in triggers[2...3] {
            #expect(t["resource-type"] as? [String] == ["document"])
            #expect(t["load-context"] as? [String] == ["child-frame"], "a frame, never the page in the tab")
        }
        #expect(Set(triggers.map { ($0["load-type"] as? [String])?.first ?? "" }) == ["first-party", "third-party"])
        // It serializes to the JSON WebKit compiles.
        let json = try JSONSerialization.data(withJSONObject: rules)
        #expect(String(decoding: json, as: UTF8.self).contains("child-frame"))
    }
}
