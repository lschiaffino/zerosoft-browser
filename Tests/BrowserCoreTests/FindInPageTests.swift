import Foundation
import Testing
@testable import BrowserCore

@Suite struct FindInPageTests {
    typealias R = FindGeometry.Rect

    @Test func normalizedQuery() {
        #expect(FindSession.normalized("") == nil)
        #expect(FindSession.normalized("   ") == nil)
        #expect(FindSession.normalized("\n\t") == nil)
        #expect(FindSession.normalized("an ") == "an ", "trailing space is kept, as in Safari and Chrome")
        #expect(FindSession.normalized("a\nb\tc") == "a b c", "pasted newlines and tabs become spaces")
        #expect(FindSession.normalized(String(repeating: "x", count: 5000))?.count == FindSession.maxQueryLength)
    }

    @Test func capCountsUTF16AndNeverSplitsACharacter() {
        // Emoji are 2 UTF-16 units each: 128 fit, none is cut in half (the
        // page script slices at 256 units and must not get a lone surrogate).
        let q = FindSession.normalized(String(repeating: "😀", count: 300))
        #expect(q?.utf16.count == 256)
        #expect(q?.count == 128)
        let mixed = FindSession.normalized(String(repeating: "a", count: 255) + "😀")
        #expect(mixed == String(repeating: "a", count: 255), "a pair that would cross the cap is dropped whole")
    }

    @Test func labelAndStepping() {
        var s = FindSession()
        #expect(s.label == "")
        s.setResults(query: "needle", count: 3, capped: false)
        #expect(s.label == "1 of 3")
        #expect(s.step(forward: true) == 1)
        #expect(s.step(forward: true) == 2)
        #expect(s.step(forward: true) == 0, "wraps forward")
        #expect(s.step(forward: false) == 2, "wraps backward")
        #expect(s.label == "3 of 3")
    }

    @Test func noResults() {
        var s = FindSession()
        s.setResults(query: "zzqx", count: 0, capped: false)
        #expect(s.label == "No results")
        #expect(s.current == nil)
        #expect(s.step(forward: true) == nil)
        #expect(s.step(forward: false) == nil)
    }

    @Test func capAndBadCounts() {
        var s = FindSession()
        s.setResults(query: "e", count: 1000, capped: true)
        #expect(s.label == "1 of 1000+")
        s.setResults(query: "e", count: 50_000, capped: false)
        #expect(s.count == FindSession.maxMatches, "a bogus count can't exceed the cap")
        #expect(s.capped)
        s.setResults(query: "e", count: -5, capped: false)
        #expect(s.label == "No results")
        s.clear()
        #expect(s == FindSession())
    }

    @Test func geometryScalesAndClips() {
        // Page zoom 2x: viewport 640 CSS px in a 1280 pt view.
        let out = FindGeometry.toView([R(x: 10, y: 20, width: 30, height: 10)], viewportWidth: 640, viewWidth: 1280, viewHeight: 800)
        #expect(out == [R(x: 20, y: 40, width: 60, height: 20)])
        // Partly above the view: clipped.
        #expect(FindGeometry.toView([R(x: 0, y: -5, width: 10, height: 10)], viewportWidth: 100, viewWidth: 100, viewHeight: 100)
                == [R(x: 0, y: 0, width: 10, height: 5)])
        // Outside, empty, non-finite, or bad viewport: dropped.
        for r in [R(x: 0, y: 200, width: 10, height: 10), R(x: 0, y: 0, width: 0, height: 10),
                  R(x: .nan, y: 0, width: 5, height: 5), R(x: 0, y: 0, width: .infinity, height: 5)] {
            #expect(FindGeometry.toView([r], viewportWidth: 100, viewWidth: 100, viewHeight: 100).isEmpty)
        }
        #expect(FindGeometry.toView([R(x: 0, y: 0, width: 5, height: 5)], viewportWidth: 0, viewWidth: 100, viewHeight: 100).isEmpty)
        #expect(FindGeometry.toView([R(x: 0, y: 0, width: 5, height: 5)], viewportWidth: .nan, viewWidth: 100, viewHeight: 100).isEmpty)
    }

    @Test func parseIsDefensive() {
        let parsed = FindGeometry.parse([[1, 2, 3, 4], [1, 2, 3], "x", [1, "a", 3, 4], [5.5, 6, 7, 8]] as [Any])
        #expect(parsed.count == 2)
        #expect(parsed.last == R(x: 5.5, y: 6, width: 7, height: 8))
        #expect(FindGeometry.parse("nope").isEmpty)
        #expect(FindGeometry.parse(nil).isEmpty)
        let many = Array(repeating: [0, 0, 1, 1], count: 5000)
        #expect(FindGeometry.parse(many).count == FindSession.maxMatches, "capped")
        #expect(FindGeometry.parse(many, limit: 64).count == 64)
    }
}

@Suite struct FindTargetTests {
    @Test func readerOnScreenIsSearched() {
        #expect(FindTarget.of(readerOpen: true, readerOnScreen: true) == .reader)
    }

    @Test func pageOtherwise() {
        #expect(FindTarget.of(readerOpen: false, readerOnScreen: false) == .page)
        // The shared Reader view still up while another tab is selected.
        #expect(FindTarget.of(readerOpen: false, readerOnScreen: true) == .page)
        // The tab is in Reader but its page isn't live (nothing on screen).
        #expect(FindTarget.of(readerOpen: true, readerOnScreen: false) == .page)
    }
}
