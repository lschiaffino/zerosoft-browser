import Foundation
import Testing
@testable import BrowserCore

@Suite struct BrowsingModeTests {
    @Test func privateWindowsKeepNothing() {
        let p = BrowsingMode.private
        #expect(p.isPrivate)
        #expect(!p.recordsHistory)
        #expect(!p.savedInSession)
        #expect(!p.keepsWebsiteData)
        #expect(p.zoomMemory == .windowCopy)
    }

    @Test func normalWindowsKeepEverything() {
        let n = BrowsingMode.normal
        #expect(!n.isPrivate)
        #expect(n.recordsHistory)
        #expect(n.savedInSession)
        #expect(n.keepsWebsiteData)
        #expect(n.zoomMemory == .shared)
    }

    @Test func sessionNeverContainsPrivateWindows() {
        let a = SessionSnapshot.Window(tabs: [.init(url: "https://a.test/", title: "A")], selected: 0)
        let secret = SessionSnapshot.Window(tabs: [.init(url: "https://secret.test/", title: "S")], selected: 0)
        let b = SessionSnapshot.Window(tabs: [.init(url: "https://b.test/", title: "B")], selected: 0)
        let empty = SessionSnapshot.Window(tabs: [], selected: 0)
        let s = SessionSnapshot.from([(.normal, a), (.private, secret), (.normal, empty), (.normal, b)])
        #expect(s.windows == [a, b])
        // Only private windows open: nothing to restore (the caller keeps the old file).
        #expect(SessionSnapshot.from([(.private, secret)]).isEmpty)
        let data = try! JSONEncoder().encode(s)
        #expect(!String(decoding: data, as: UTF8.self).contains("secret.test"))
    }

    @Test func sessionKeepsTheWindowCap() {
        let w = SessionSnapshot.Window(tabs: [.init(url: "https://a.test/", title: nil)], selected: 0)
        let many = Array(repeating: (BrowsingMode.normal, w), count: SessionSnapshot.maxWindows + 5)
        #expect(SessionSnapshot.from(many.map { (mode: $0.0, window: $0.1) }).windows.count == SessionSnapshot.maxWindows)
    }

    @Test func aPrivateZoomCopyNeverChangesTheSharedSettings() {
        var shared = SiteZoom()
        let now = Date()
        _ = shared.set(1.25, for: URL(string: "https://a.test/"), at: now)
        var copy = shared // what a private window starts with
        _ = copy.set(2.0, for: URL(string: "https://a.test/x"), at: now)
        _ = copy.set(1.5, for: URL(string: "https://private-only.test/"), at: now)
        #expect(copy.factor(for: URL(string: "https://a.test/")) == 2.0)
        #expect(shared.factor(for: URL(string: "https://a.test/")) == 1.25)
        #expect(shared.factor(for: URL(string: "https://private-only.test/")) == 1.0)
    }
}
