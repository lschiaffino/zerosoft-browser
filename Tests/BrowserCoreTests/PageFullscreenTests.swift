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
        let screen = CGRect(x: 0, y: 0, width: 1920, height: 1080), long = PageFullscreen.noticeSeconds + 1
        func again(_ x: Double, _ y: Double, was: Bool = false, up: Bool = false, since: Double = long) -> Bool {
            PageFullscreen.showsNoticeAgain(mouse: CGPoint(x: x, y: y), screen: screen, wasAtEdge: was, noticeUp: up, secondsSinceShown: since)
        }
        // Arriving at the edge, the notice gone for a while: back.
        #expect(again(960, 1080))
        #expect(again(960, 1077))
        #expect(again(0, 1080) && again(1919, 1080))
        // Just under the zone, or in the page.
        #expect(!again(960, 1075))
        #expect(!again(960, 500))
        // Resting there: not again and again.
        #expect(!again(960, 1080, was: true))
        // Already up, or only just gone.
        #expect(!again(960, 1080, up: true))
        #expect(!again(960, 1080, since: PageFullscreen.noticeSeconds))
    }

    @Test func edgeIsOnTheFullScreenScreenOnly() {
        // Screen 2 to the right, tops lined up: screen 1's menu bar isn't its edge.
        let second = CGRect(x: 1920, y: 0, width: 1920, height: 1080)
        #expect(!PageFullscreen.isAtEdge(CGPoint(x: 900, y: 1080), screen: second))
        #expect(PageFullscreen.isAtEdge(CGPoint(x: 2500, y: 1079), screen: second))
        // A screen stacked above: all of it is past this one's top, not its edge.
        let lower = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        #expect(!PageFullscreen.isAtEdge(CGPoint(x: 900, y: 1500), screen: lower))
        #expect(!PageFullscreen.isAtEdge(CGPoint(x: 900, y: 1085), screen: lower))
        // A window on no screen has no edge.
        #expect(!PageFullscreen.isAtEdge(CGPoint(x: 0, y: 0), screen: .zero))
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

    @Test func questionsWaitTheRightWay() {
        // The page waits inside alert()/print(): WebKit finishes the exit only
        // after the answer, so those go up as soon as its window is off screen.
        #expect(PageFullscreen.wait(for: .dialog) == .offScreen)
        #expect(PageFullscreen.wait(for: .print) == .offScreen)
        // The rest don't stop the page: they wait until it is back in the browser window.
        #expect(PageFullscreen.wait(for: .cameraOrMicrophone) == .backInWindow)
        #expect(PageFullscreen.wait(for: .fileChooser) == .backInWindow)
        #expect(PageFullscreen.wait(for: .download) == .backInWindow)
        #expect(PageFullscreen.wait(for: .location) == .backInWindow)
        #expect(PageFullscreen.Question.allCases.count == 6)
    }

    @Test func noFullScreenOverAQuestion() {
        #expect(PageFullscreen.refusesEntering(questionUp: true))
        #expect(!PageFullscreen.refusesEntering(questionUp: false))
    }

    @Test func noShortcutWithoutModifiersOrKey() {
        // Plain keys (Escape, Space, arrows) belong to the page and to WebKit's own Esc.
        #expect(!MenuShortcut.matches(keyEquivalent: "\u{1b}", mask: [], chars: "\u{1b}", mods: []))
        #expect(!MenuShortcut.matches(keyEquivalent: "", mask: .command, chars: "w", mods: .command))
        #expect(!MenuShortcut.matches(keyEquivalent: "w", mask: .command, chars: "", mods: .command))
    }
}
