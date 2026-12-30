import Foundation
import Testing
@testable import BrowserCore

@Suite struct LinkClickTests {
    @Test func modifiersAndButtons() {
        func d(cmd: Bool = false, shift: Bool = false, ctrl: Bool = false, button: Int = 0) -> LinkClick.Disposition {
            LinkClick.disposition(command: cmd, shift: shift, control: ctrl, button: button)
        }
        #expect(d() == .asUsual)
        #expect(d(button: 1) == .asUsual)
        #expect(d(cmd: true) == .newTab(foreground: false))
        #expect(d(cmd: true, shift: true) == .newTab(foreground: true))
        #expect(d(button: 4) == .newTab(foreground: false))
        #expect(d(shift: true, button: 4) == .newTab(foreground: true))
        // ⇧ or ⌃ alone, a right-click: the page's.
        #expect(d(shift: true) == .asUsual)
        #expect(d(ctrl: true) == .asUsual)
        #expect(d(cmd: true, ctrl: true) == .asUsual)
        #expect(d(button: 2) == .asUsual)
    }

    @Test func whichClicksMayOpenATab() {
        let web = URL(string: "https://a.example/p")!
        #expect(LinkClick.canOpenInNewTab(userClick: true, method: "GET", fromMainFrame: true, isRedirect: false, target: web))
        #expect(LinkClick.canOpenInNewTab(userClick: true, method: nil, fromMainFrame: true, isRedirect: false, target: URL(string: "http://a.example/")))
        // A page's synthetic click, a frame, a form POST, a redirect.
        #expect(!LinkClick.canOpenInNewTab(userClick: false, method: "GET", fromMainFrame: true, isRedirect: false, target: web))
        #expect(!LinkClick.canOpenInNewTab(userClick: true, method: "GET", fromMainFrame: false, isRedirect: false, target: web))
        #expect(!LinkClick.canOpenInNewTab(userClick: true, method: "POST", fromMainFrame: true, isRedirect: false, target: web))
        #expect(!LinkClick.canOpenInNewTab(userClick: true, method: "GET", fromMainFrame: true, isRedirect: true, target: web))
        // Only web addresses.
        for s in ["file:///etc/passwd", "data:text/html,x", "javascript:alert(1)", "about:blank", "blob:https://a.example/1"] {
            #expect(!LinkClick.canOpenInNewTab(userClick: true, method: "GET", fromMainFrame: true, isRedirect: false, target: URL(string: s)), "\(s)")
        }
        #expect(!LinkClick.canOpenInNewTab(userClick: true, method: "GET", fromMainFrame: true, isRedirect: false, target: nil))
    }
}
