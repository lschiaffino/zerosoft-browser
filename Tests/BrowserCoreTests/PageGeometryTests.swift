import Testing
@testable import BrowserCore

@Suite struct PageGeometryTests {
    @Test func aPageThatFillsItsPlaceIsFine() {
        #expect(PageGeometry.problem(pageMinX: 0, pageWidth: 1280, expectedMinX: 0, contentWidth: 1280, webViewMinX: 0, webViewWidth: 1280) == nil)
        // Right of a 220 pt tab column, with the agent open (the page ends before the window does).
        #expect(PageGeometry.problem(pageMinX: 220, pageWidth: 700, expectedMinX: 220, contentWidth: 1280, webViewMinX: 220, webViewWidth: 700) == nil)
    }

    @Test func theRegressionFromPR95IsCaught() {
        // What the pin test's web view measured: x = 1279, 0 pt wide.
        let p = PageGeometry.problem(pageMinX: 1279, pageWidth: 0, expectedMinX: 0, contentWidth: 1280, webViewMinX: 1279, webViewWidth: 0)
        #expect(p == "the page is 0 pt wide")
    }

    @Test func eachWayOfBeingWrongIsNamed() {
        #expect(PageGeometry.problem(pageMinX: 40, pageWidth: 1240, expectedMinX: 0, contentWidth: 1280, webViewMinX: 40, webViewWidth: 1240)
                == "the page starts at x = 40, not 0")
        #expect(PageGeometry.problem(pageMinX: 0, pageWidth: 1400, expectedMinX: 0, contentWidth: 1280, webViewMinX: 0, webViewWidth: 1400)
                == "the page runs 120 pt past the window")
        #expect(PageGeometry.problem(pageMinX: 0, pageWidth: 1280, expectedMinX: 0, contentWidth: 1280, webViewMinX: 0, webViewWidth: 300)
                == "the web view is 300 pt wide in a 1280 pt page")
        #expect(PageGeometry.problem(pageMinX: 0, pageWidth: 1280, expectedMinX: 0, contentWidth: 1280, webViewMinX: 200, webViewWidth: 1280)
                == "the web view starts at x = 200, the page at 0", "a web view shifted inside a page in the right place")
        #expect(PageGeometry.problem(pageMinX: .nan, pageWidth: 1280, expectedMinX: 0, contentWidth: 1280, webViewMinX: .nan, webViewWidth: 1280)
                == "the page's frame isn't a number")
        #expect(PageGeometry.problem(pageMinX: 0.3, pageWidth: 1280, expectedMinX: 0, contentWidth: 1280.2, webViewMinX: 0.3, webViewWidth: 1279.8) == nil,
                "half a point of rounding is fine")
    }
}
