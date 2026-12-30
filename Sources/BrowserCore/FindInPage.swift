import Foundation

/// State of the find bar for one page: what was searched, how many matches
/// the page has, and which one is current. UI-free so it can be unit-tested;
/// the matching itself runs in an isolated content world (find.js) so the
/// page never sees the query.
public struct FindSession: Equatable, Sendable {
    /// Matches beyond this are not counted or highlighted (keeps a huge page
    /// responsive; the label then says "1000+").
    public static let maxMatches = 1000
    /// Longest query sent to the page script, in UTF-16 units (what the
    /// script counts), never splitting a character.
    public static let maxQueryLength = 256

    public private(set) var query = ""
    public private(set) var count = 0
    public private(set) var capped = false
    /// 0-based index of the current match, nil when there is none.
    public private(set) var current: Int?

    public init() {}

    /// The text actually searched for: newlines and tabs become spaces and
    /// the query is capped. Leading/trailing spaces are kept (Safari and
    /// Chrome search for "an " as typed). Nil means "nothing to search".
    public static func normalized(_ raw: String) -> String? {
        var s = ""
        var units = 0
        for ch in raw {
            let c: Character = ch.isNewline || ch == "\t" ? " " : ch
            units += c.utf16.count
            if units > maxQueryLength { break }
            s.append(c)
        }
        return s.allSatisfy({ $0 == " " }) ? nil : s
    }

    /// New results for `query`. The first match becomes current.
    public mutating func setResults(query: String, count: Int, capped: Bool) {
        self.query = query
        self.count = max(0, min(count, Self.maxMatches))
        self.capped = capped || count > Self.maxMatches
        current = self.count > 0 ? 0 : nil
    }

    public mutating func clear() { self = FindSession() }

    /// Next (or previous) match, wrapping around like Safari and Chrome.
    @discardableResult
    public mutating func step(forward: Bool) -> Int? {
        guard count > 0 else { current = nil; return nil }
        let i = current ?? (forward ? -1 : 0)
        current = ((forward ? i + 1 : i - 1) % count + count) % count
        return current
    }

    /// "3 of 12", "1 of 1000+", "No results", or "" before any search.
    public var label: String {
        if query.isEmpty { return "" }
        guard count > 0, let current else { return "No results" }
        return "\(current + 1) of \(count)\(capped ? "+" : "")"
    }
}

/// Converts rectangles reported by find.js (CSS pixels of the visual
/// viewport) into points of the web view, top-left origin.
public enum FindGeometry {
    public struct Rect: Equatable, Sendable {
        public var x, y, width, height: Double
        public init(x: Double, y: Double, width: Double, height: Double) {
            self.x = x; self.y = y; self.width = width; self.height = height
        }
    }

    /// `viewportWidth` is the page's visual viewport width in CSS pixels;
    /// `viewWidth` the web view's width in points. Their ratio covers page
    /// zoom and pinch magnification. Rects fully outside the view, empty, or
    /// non-finite are dropped; the rest are clipped to the view.
    public static func toView(_ rects: [Rect], viewportWidth: Double, viewWidth: Double, viewHeight: Double) -> [Rect] {
        guard viewportWidth.isFinite, viewportWidth > 0, viewWidth > 0, viewHeight > 0 else { return [] }
        let k = viewWidth / viewportWidth
        guard k.isFinite, k > 0 else { return [] }
        return rects.compactMap { r in
            guard [r.x, r.y, r.width, r.height].allSatisfy({ $0.isFinite }), r.width > 0, r.height > 0 else { return nil }
            let x0 = max(0, r.x * k), y0 = max(0, r.y * k)
            let x1 = min(viewWidth, (r.x + r.width) * k), y1 = min(viewHeight, (r.y + r.height) * k)
            guard x1 > x0, y1 > y0 else { return nil }
            return Rect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
        }
    }

    /// Parses `[[x, y, w, h], ...]` from the script message; anything else is ignored.
    public static func parse(_ value: Any?, limit: Int = FindSession.maxMatches) -> [Rect] {
        guard let list = value as? [Any] else { return [] }
        var out: [Rect] = []
        for item in list.prefix(limit) {
            guard let a = item as? [Any], a.count == 4 else { continue }
            let n = a.compactMap { ($0 as? NSNumber)?.doubleValue }
            guard n.count == 4 else { continue }
            out.append(Rect(x: n[0], y: n[1], width: n[2], height: n[3]))
        }
        return out
    }
}

/// What find searches: the Reader article while Reader is up over the page
/// (Safari and Firefox search Reader; Chrome's side-panel reading mode
/// can't be searched), the page otherwise. Reader "open" for the tab but not
/// on screen (no live page under it) searches the page.
public enum FindTarget: Equatable, Sendable {
    case page, reader

    public static func of(readerOpen: Bool, readerOnScreen: Bool) -> FindTarget {
        readerOpen && readerOnScreen ? .reader : .page
    }
}
