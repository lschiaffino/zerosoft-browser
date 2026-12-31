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

    /// What VoiceOver says after a keystroke in the search field, as the
    /// footer would: "3 pages", "No Results". Nothing once the field is
    /// empty again (the full list is back, which needs no count read out).
    /// With history off the window says so itself: nothing to count.
    public static func announcement(count: Int, query: String, enabled: Bool = true) -> String? {
        guard enabled, !query.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return count == 0 ? "No Results" : countText(count)
    }
}

/// How Show All History opens the pages picked with Return or a double-click.
/// Plain: new tabs of the front window, the last one in front. ⌘: new tabs
/// behind its current tab, and the History window stays up to pick more; ⇧⌘
/// brings them forward. "Switch to new tabs right away" swaps ⌘ and ⇧⌘, the
/// same rule as a ⌘-clicked link (`LinkClick`). ⌥ and ⌃ mean nothing here.
public enum HistoryOpen {
    public enum Disposition: Equatable, Sendable {
        case newTabs(foreground: Bool)
        case newWindow
    }

    public static func disposition(command: Bool, shift: Bool, switchToNewTabs: Bool = false) -> Disposition {
        guard command else { return .newTabs(foreground: true) }
        return .newTabs(foreground: shift != switchToNewTabs)
    }

    /// Where the next background tab of one batch is asked to go: right after
    /// the one before it (where it actually landed: a pinned current tab sends
    /// the first past the pinned block), else right after the current tab,
    /// else at the end. So the batch keeps list order.
    public static func backgroundIndex(previous: Int?, current: Int?, count: Int) -> Int {
        if let previous, previous >= 0, previous < count { return previous + 1 }
        guard let current, current >= 0, current < count else { return count }
        return current + 1
    }
}
