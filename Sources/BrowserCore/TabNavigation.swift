import Foundation

/// Index math for tab keyboard shortcuts, matching Safari and Chrome:
/// ⌘1…⌘8 select that tab, ⌘9 the last one; ⌃Tab / ⌘⇧] next and
/// ⌃⇧Tab / ⌘⇧[ previous, wrapping around.
public enum TabNavigation {
    /// Tab for ⌘`digit` (1…9) among `count` tabs, or nil if there is none.
    public static func index(forDigit digit: Int, count: Int) -> Int? {
        guard count > 0, (1...9).contains(digit) else { return nil }
        if digit == 9 { return count - 1 }
        return digit <= count ? digit - 1 : nil
    }

    /// Digit 1…9 for a physical number-row key, by key code, so ⌘1…⌘9 work on
    /// layouts where those keys type other characters (AZERTY: & é " …).
    public static func digit(forKeyCode code: UInt16) -> Int? {
        let codes: [UInt16: Int] = [18: 1, 19: 2, 20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8, 25: 9]
        return codes[code]
    }

    /// Next (`offset` 1) or previous (-1) tab, wrapping.
    public static func index(from current: Int, offset: Int, count: Int) -> Int? {
        guard count > 0, (0..<count).contains(current) else { return nil }
        return ((current + offset) % count + count) % count
    }
}

/// Which tabs "Close Other Tabs" (⌥⌘W) and "Close Tabs to the Right" close,
/// in the order to close them: right to left, so each recorded index is the
/// tab's place at the time and ⌘⇧T, newest first, puts them all back where
/// they were.
public enum TabClosing {
    /// Every tab but `keep`: the ones to its right (last first), then the
    /// ones to its left (nearest first, ending with the first tab).
    public static func others(keeping keep: Int, count: Int) -> [Int] {
        guard (0..<count).contains(keep) else { return [] }
        return Array((keep + 1..<count).reversed()) + Array((0..<keep).reversed())
    }

    /// The tabs after `index`, last first.
    public static func toTheRight(of index: Int, count: Int) -> [Int] {
        guard (0..<count).contains(index) else { return [] }
        return Array((index + 1..<count).reversed())
    }

    /// Closing more tabs than ⌘⇧T can bring back asks first.
    public static func needsConfirmation(closing n: Int, reopenable limit: Int) -> Bool { n > limit }
}

/// Recently closed tabs for ⌘⇧T, newest last, capped. Only kept in memory
/// (never written to disk), like a private window's history.
public struct ClosedTabStack<Entry> {
    public private(set) var entries: [Entry] = []
    public let limit: Int

    public init(limit: Int = 20) { self.limit = max(1, limit) }

    public mutating func push(_ entry: Entry) {
        entries.append(entry)
        if entries.count > limit { entries.removeFirst(entries.count - limit) }
    }

    public mutating func pop() -> Entry? { entries.popLast() }

    /// Takes out every entry, newest first: the order that puts each closed
    /// tab back in its own place (Recently Closed ▸ Reopen All Tabs).
    public mutating func popAll() -> [Entry] {
        defer { entries = [] }
        return entries.reversed()
    }

    /// Takes out one entry (Search Tabs reopens a chosen closed tab, not only the last).
    public mutating func remove(at index: Int) -> Entry? {
        entries.indices.contains(index) ? entries.remove(at: index) : nil
    }
    public var isEmpty: Bool { entries.isEmpty }
}

extension ClosedTabStack: Sendable where Entry: Sendable {}

/// What the address bar should show. It follows the page unless the user is
/// typing in it — then their text wins until they press Return or Escape or
/// switch tabs (Safari/Chrome behavior).
public struct AddressBarState: Equatable, Sendable {
    public private(set) var text = ""
    public private(set) var userIsEditing = false

    public init() {}

    /// The page's URL changed (navigation, tab switch already handled).
    public mutating func pageURLChanged(_ url: String?) {
        if !userIsEditing { text = url ?? "" }
    }

    public mutating func userTyped(_ text: String) {
        self.text = text
        userIsEditing = true
    }

    /// Return, Escape, tab switch, or the field lost focus (user clicked into
    /// the page): show the page's real address again, so a navigation while
    /// stale text sits in the bar can never look like the typed site.
    public mutating func reset(to url: String?) {
        userIsEditing = false
        text = url ?? ""
    }
}
