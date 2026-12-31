import Foundation

/// Show All History (⌘Y): every kept page, newest first, grouped by the day
/// it was last visited, filtered by what is typed in the search field.
public enum HistoryList {
    public struct Day: Equatable, Sendable {
        /// The start of the day, in the calendar given.
        public let start: Date
        public var entries: [HistoryEntry]
    }

    /// Newest first. Every whitespace-separated term of `query` must appear
    /// in the page's address (without scheme or "www.") or its title, as in
    /// the address bar; an empty query lists everything.
    public static func days(_ history: History, query: String = "", calendar: Calendar = .current) -> [Day] {
        let terms = History.normalizedQuery(query).split(whereSeparator: \.isWhitespace).map { Array($0.utf8) }
        let pages = history.entries.values
            .filter { terms.isEmpty || $0.matches(terms) }
            .sorted { ($0.lastVisit, $0.url) > ($1.lastVisit, $1.url) }
        var out: [Day] = []
        for e in pages {
            let start = calendar.startOfDay(for: e.lastVisit)
            if out.last?.start == start { out[out.count - 1].entries.append(e) } else { out.append(Day(start: start, entries: [e])) }
        }
        return out
    }

    /// "Today", "Yesterday", else the full date ("Monday, December 28, 2026").
    public static func title(of day: Date, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let today = calendar.startOfDay(for: now)
        if calendar.isDate(day, inSameDayAs: today) { return "Today" }
        if let y = calendar.date(byAdding: .day, value: -1, to: today), calendar.isDate(day, inSameDayAs: y) { return "Yesterday" }
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = locale
        f.dateStyle = .full
        f.timeStyle = .none
        return f.string(from: day)
    }

    /// What one search found, for the window's footer and VoiceOver.
    public static func countText(_ n: Int) -> String { n == 1 ? "1 page" : "\(n) pages" }
}
