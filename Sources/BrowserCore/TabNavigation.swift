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

    /// Next (`offset` 1) or previous (-1) tab, wrapping.
    public static func index(from current: Int, offset: Int, count: Int) -> Int? {
        guard count > 0, (0..<count).contains(current) else { return nil }
        return ((current + offset) % count + count) % count
    }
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

    /// Return pressed, Escape pressed, or tab switched: show the page again.
    public mutating func reset(to url: String?) {
        userIsEditing = false
        text = url ?? ""
    }
}
