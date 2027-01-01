import Foundation
import Testing
@testable import BrowserCore

@Suite struct PageFullscreenTests {
    @Test func noticeNamesTheTopSite() {
        #expect(PageFullscreen.noticeTitle(pageURL: URL(string: "https://news.example/video?id=1")) == "news.example is full screen")
        #expect(PageFullscreen.noticeTitle(pageURL: URL(string: "http://127.0.0.1:8831/index.html")) == "127.0.0.1 is full screen")
        // As the address bar shows it: Unicode when safe.
        #expect(PageFullscreen.noticeTitle(pageURL: URL(string: "https://xn--mnchen-3ya.de/")) == "münchen.de is full screen")
        // A user name before the host never reaches the notice (paypal.com@evil.example is evil.example).
        #expect(PageFullscreen.noticeTitle(pageURL: URL(string: "https://paypal.com@evil.example/")) == "evil.example is full screen")
    }

    @Test func noticeWithoutAHost() {
        #expect(PageFullscreen.noticeTitle(pageURL: nil) == "This page is full screen")
        #expect(PageFullscreen.noticeTitle(pageURL: URL(string: "about:blank")) == "This page is full screen")
        #expect(PageFullscreen.noticeTitle(pageURL: URL(fileURLWithPath: "/tmp/x.html")) == "This page is full screen")
        // data: and blob: pages can't borrow a site name.
        #expect(PageFullscreen.noticeTitle(pageURL: URL(string: "data:text/html,<h1>bank.example</h1>")) == "This page is full screen")
    }

    @Test func browserShortcutsLeaveFirstButEditingStays() {
        for a in ["performClose:", "newTab:", "focusAddressBar:", "toggleFullScreen:", "showFind:", "reload:", "newWindow:"] {
            #expect(PageFullscreen.leavesFullscreenFirst(action: a), "\(a)")
        }
        for a in ["copy:", "paste:", "cut:", "selectAll:", "undo:", "redo:", "terminate:"] {
            #expect(!PageFullscreen.leavesFullscreenFirst(action: a), "\(a)")
        }
        #expect(!PageFullscreen.leavesFullscreenFirst(action: nil))
    }

    @Test func noticeComesBackAtTheTopEdge() {
        let top = 1080.0, long = PageFullscreen.noticeSeconds + 1
        // Arriving at the edge, the notice gone for a while: back.
        #expect(PageFullscreen.showsNoticeAgain(mouseY: top, screenTop: top, wasAtEdge: false, noticeUp: false, secondsSinceShown: long))
        #expect(PageFullscreen.showsNoticeAgain(mouseY: top - 3, screenTop: top, wasAtEdge: false, noticeUp: false, secondsSinceShown: long))
        // Not at the edge.
        #expect(!PageFullscreen.showsNoticeAgain(mouseY: top - 20, screenTop: top, wasAtEdge: false, noticeUp: false, secondsSinceShown: long))
        // Resting there: not again and again.
        #expect(!PageFullscreen.showsNoticeAgain(mouseY: top, screenTop: top, wasAtEdge: true, noticeUp: false, secondsSinceShown: long))
        // Already up, or only just gone.
        #expect(!PageFullscreen.showsNoticeAgain(mouseY: top, screenTop: top, wasAtEdge: false, noticeUp: true, secondsSinceShown: long))
        #expect(!PageFullscreen.showsNoticeAgain(mouseY: top, screenTop: top, wasAtEdge: false, noticeUp: false, secondsSinceShown: PageFullscreen.noticeSeconds))
        // At or past the top (a rounding pixel over): the edge.
        #expect(PageFullscreen.isAtEdge(mouseY: top + 50, screenTop: top))
    }

    @Test func letterShortcuts() {
        // ⌘W
        #expect(MenuShortcut.matches(keyEquivalent: "w", mask: .command, chars: "w", mods: .command))
        #expect(!MenuShortcut.matches(keyEquivalent: "w", mask: .command, chars: "w", mods: [.command, .shift]))
        #expect(!MenuShortcut.matches(keyEquivalent: "w", mask: .command, chars: "w", mods: []))
        // ⇧⌘T: written as "T" with ⌘, or "t" with ⇧⌘; Shift makes the typed letter uppercase.
        #expect(MenuShortcut.matches(keyEquivalent: "T", mask: .command, chars: "T", mods: [.command, .shift]))
        #expect(MenuShortcut.matches(keyEquivalent: "t", mask: [.command, .shift], chars: "T", mods: [.command, .shift]))
        #expect(!MenuShortcut.matches(keyEquivalent: "T", mask: .command, chars: "t", mods: .command))
        // ⌃⌘F
        #expect(MenuShortcut.matches(keyEquivalent: "f", mask: [.command, .control], chars: "f", mods: [.command, .control]))
        #expect(!MenuShortcut.matches(keyEquivalent: "f", mask: [.command, .control], chars: "f", mods: .command))
    }

    @Test func symbolShortcuts() {
        // ⇧⌘{ written as "{" with ⌘ (Shift implied by the symbol) or with ⇧⌘.
        #expect(MenuShortcut.matches(keyEquivalent: "{", mask: .command, chars: "{", mods: [.command, .shift]))
        #expect(MenuShortcut.matches(keyEquivalent: "{", mask: [.command, .shift], chars: "{", mods: [.command, .shift]))
        #expect(MenuShortcut.matches(keyEquivalent: "[", mask: .command, chars: "[", mods: .command))
        #expect(!MenuShortcut.matches(keyEquivalent: "[", mask: .command, chars: "{", mods: [.command, .shift]))
        #expect(MenuShortcut.matches(keyEquivalent: "=", mask: .command, chars: "=", mods: .command))
    }

    @Test func noShortcutWithoutModifiersOrKey() {
        // Plain keys (Escape, Space, arrows) belong to the page and to WebKit's own Esc.
        #expect(!MenuShortcut.matches(keyEquivalent: "\u{1b}", mask: [], chars: "\u{1b}", mods: []))
        #expect(!MenuShortcut.matches(keyEquivalent: "", mask: .command, chars: "w", mods: .command))
        #expect(!MenuShortcut.matches(keyEquivalent: "w", mask: .command, chars: "", mods: .command))
    }
}
