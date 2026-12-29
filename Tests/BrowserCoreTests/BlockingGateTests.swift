import Foundation
import Testing
@testable import BrowserCore

@Suite struct BlockingGateTests {
    @Test func onlyAboutGoesAheadWhileTheRulesCompile() {
        for s in ["about:blank", "about:srcdoc", "ABOUT:blank"] {
            #expect(!BlockingGate.mustWait(URL(string: s), rulesReady: false), "\(s)")
        }
        for s in ["https://news.ycombinator.com/", "http://127.0.0.1:8807/", "data:text/html,<script src=https://t.example/x.js></script>",
                  "blob:https://example.com/uuid", "file:///tmp/a.html", "ws://example.com/", "zerosoft://start"] {
            #expect(BlockingGate.mustWait(URL(string: s), rulesReady: false), "\(s) waits")
        }
        #expect(BlockingGate.mustWait(nil, rulesReady: false), "no address: waits (fail closed)")
    }

    @Test func nothingWaitsOnceTheRulesAreIn() {
        for s in ["https://example.com/", "about:blank", "data:text/html,hi"] {
            #expect(!BlockingGate.mustWait(URL(string: s), rulesReady: true), "\(s)")
        }
        #expect(!BlockingGate.mustWait(nil, rulesReady: true))
    }
}
