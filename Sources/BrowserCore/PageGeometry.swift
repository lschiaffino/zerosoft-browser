import Foundation

/// Where the page sits in a browser window, checked by `--selftest` so a
/// layout regression fails loudly instead of looking like a flaky click
/// test. (#95 left the page without a left edge: 0 pt wide at the window's
/// right edge, and every click into it was lost.) Window points, x only.
public enum PageGeometry {
    /// What's wrong with the page's frame, or nil if it's fine.
    /// - page: the page container's left edge and width.
    /// - expectedMinX: where it should start (0, or right of the tab column).
    /// - contentWidth: the window's content width.
    /// - webViewMinX, webViewWidth: the tab's web view (it fills the container).
    public static func problem(pageMinX: Double, pageWidth: Double, expectedMinX: Double,
                               contentWidth: Double, webViewMinX: Double, webViewWidth: Double) -> String? {
        let slop = 0.5
        guard [pageMinX, pageWidth, expectedMinX, contentWidth, webViewMinX, webViewWidth].allSatisfy(\.isFinite) else {
            return "the page's frame isn't a number"
        }
        if pageWidth < 1 || webViewWidth < 1 {
            return "the page is \(Int(min(pageWidth, webViewWidth))) pt wide"
        }
        if abs(pageMinX - expectedMinX) > slop {
            return "the page starts at x = \(Int(pageMinX)), not \(Int(expectedMinX))"
        }
        if pageMinX + pageWidth > contentWidth + slop {
            return "the page runs \(Int(pageMinX + pageWidth - contentWidth)) pt past the window"
        }
        if abs(webViewMinX - pageMinX) > slop {
            return "the web view starts at x = \(Int(webViewMinX)), the page at \(Int(pageMinX))"
        }
        if abs(webViewWidth - pageWidth) > slop {
            return "the web view is \(Int(webViewWidth)) pt wide in a \(Int(pageWidth)) pt page"
        }
        return nil
    }
}
