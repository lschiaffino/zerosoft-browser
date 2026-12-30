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

    @Test func switchToNewTabsSwapsShift() {
        func d(cmd: Bool = false, shift: Bool = false, ctrl: Bool = false, button: Int = 0) -> LinkClick.Disposition {
            LinkClick.disposition(command: cmd, shift: shift, control: ctrl, button: button, switchToNewTabs: true)
        }
        #expect(d(cmd: true) == .newTab(foreground: true))
        #expect(d(cmd: true, shift: true) == .newTab(foreground: false))
        #expect(d(button: 4) == .newTab(foreground: true))
        #expect(d(shift: true, button: 4) == .newTab(foreground: false))
        // It never turns a plain or ⌃ click into a new tab.
        #expect(d() == .asUsual)
        #expect(d(shift: true) == .asUsual)
        #expect(d(cmd: true, ctrl: true) == .asUsual)
    }

    @Test func optionClickDownloads() {
        #expect(LinkClick.downloads(command: false, shift: false, control: false, option: true, button: 0))
        #expect(LinkClick.downloads(command: false, shift: false, control: false, option: true, button: 1))
        // Plain, with another modifier too (⌘⌥, ⇧⌥, ⌃⌥), or another button.
        #expect(!LinkClick.downloads(command: false, shift: false, control: false, option: false, button: 0))
        #expect(!LinkClick.downloads(command: true, shift: false, control: false, option: true, button: 0))
        #expect(!LinkClick.downloads(command: false, shift: true, control: false, option: true, button: 0))
        #expect(!LinkClick.downloads(command: false, shift: false, control: true, option: true, button: 0))
        #expect(!LinkClick.downloads(command: false, shift: false, control: false, option: true, button: 4))
        #expect(!LinkClick.downloads(command: false, shift: false, control: false, option: true, button: 2))
        // ⌥ doesn't change where a ⌘-click or a plain click goes.
        #expect(LinkClick.disposition(command: false, shift: false, control: false, button: 0) == .asUsual)
    }

    @Test func sameOriginForOptionClickCleaning() {
        let u = URL(string: "https://a.example/f.pdf?fbclid=x")!
        #expect(LinkClick.sameOrigin(scheme: "https", host: "a.example", port: 0, u))
        #expect(LinkClick.sameOrigin(scheme: "https", host: "A.example", port: 443, u))
        #expect(LinkClick.sameOrigin(scheme: "http", host: "127.0.0.1", port: 8812, URL(string: "http://127.0.0.1:8812/p")!))
        // Another site, subdomain, scheme or port; an opaque origin.
        #expect(!LinkClick.sameOrigin(scheme: "https", host: "b.example", port: 0, u))
        #expect(!LinkClick.sameOrigin(scheme: "https", host: "cdn.a.example", port: 0, u))
        #expect(!LinkClick.sameOrigin(scheme: "http", host: "a.example", port: 0, u))
        #expect(!LinkClick.sameOrigin(scheme: "https", host: "a.example", port: 8443, u))
        #expect(!LinkClick.sameOrigin(scheme: "", host: "", port: 0, u))
        #expect(!LinkClick.sameOrigin(scheme: "file", host: "", port: 0, URL(string: "file:///etc/passwd")!))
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

@Suite struct LinkMenuTests {
    @Test func webLinksGetTheOpenItems() {
        let web = URL(string: "https://a.example/p?q=1")!
        #expect(LinkMenu.items(link: web, isPrivate: false) == [.newTab, .newWindow, .newPrivateWindow])
        #expect(LinkMenu.items(link: URL(string: "HTTP://a.example/"), isPrivate: false).count == 3)
        // A private window's new window is private already: no ⌥ item.
        #expect(LinkMenu.items(link: web, isPrivate: true) == [.newTab, .newWindow])
    }

    @Test func otherLinksKeepWebKitsMenu() {
        for s in ["javascript:alert(1)", "mailto:a@b.example", "file:///etc/passwd", "data:text/html,x",
                  "blob:https://a.example/1", "about:blank", "http:///nohost"] {
            #expect(LinkMenu.items(link: URL(string: s), isPrivate: false).isEmpty, "\(s)")
        }
        #expect(LinkMenu.items(link: nil, isPrivate: false).isEmpty)
    }

    @Test func titlesAsInSafari() {
        #expect(LinkMenu.title(.newTab) == "Open Link in New Tab")
        #expect(LinkMenu.title(.newWindow) == "Open Link in New Window")
        #expect(LinkMenu.title(.newPrivateWindow) == "Open Link in New Private Window")
    }
}

@Suite struct ImageMenuTests {
    @Test func webImagesGetNewTabAndNewWindow() {
        #expect(ImageMenu.items(image: URL(string: "https://img.example/a.png?w=2")) == [.newTab, .newWindow])
        #expect(ImageMenu.items(image: URL(string: "HTTP://img.example/a.jpg")) == [.newTab, .newWindow])
    }

    @Test func otherImagesKeepWebKitsMenu() {
        // data: and blob: would open a blank tab; the rest aren't web pages.
        for s in ["data:image/png;base64,iVBORw0KGgo=", "blob:https://a.example/1", "file:///tmp/a.png",
                  "about:blank", "javascript:alert(1)", "http:///nohost"] {
            #expect(ImageMenu.items(image: URL(string: s)).isEmpty, "\(s)")
        }
        #expect(ImageMenu.items(image: nil).isEmpty)
    }

    @Test func titlesAsInSafari() {
        #expect(ImageMenu.title(.newTab) == "Open Image in New Tab")
        #expect(ImageMenu.title(.newWindow) == "Open Image in New Window")
    }
}
