import Foundation

/// `window.print()` from a page, decided per tab. The print sheet is real
/// browser UI over the window, so a page can't use it to lock the tab:
/// - only the tab in front, with no other sheet up, may open it;
/// - a page gets at most `maxPerPage` print sheets until the user types an
///   address (a reload or a script navigation doesn't reset the count);
/// - after a sheet closes, a new request within `cooldown` seconds is
///   ignored, so a page calling print() in a loop can't put the sheet back
///   the moment it goes;
/// - a tab whose dialogs the user silenced ("Don't allow more dialogs")
///   gets no print sheet either.
/// An ignored request returns to the page at once, as if cancelled.
/// ⌘P and File ▸ Print… are the user's own and never go through this.
public struct PagePrintGate: Sendable {
    public static let maxPerPage = 3
    public static let cooldown: TimeInterval = 2

    public private(set) var shownThisPage = 0
    public private(set) var showing = false
    private var lastClosed: TimeInterval?

    public init() {}

    public func allows(isFrontTab: Bool, busy: Bool, silenced: Bool, now: TimeInterval) -> Bool {
        guard isFrontTab, !busy, !silenced, !showing, shownThisPage < Self.maxPerPage else { return false }
        if let lastClosed, now - lastClosed < Self.cooldown { return false }
        return true
    }

    public mutating func didShow() {
        shownThisPage += 1
        showing = true
    }

    public mutating func didClose(now: TimeInterval) {
        showing = false
        lastClosed = now
    }

    /// The user typed an address in this tab: the page gets its prints back.
    public mutating func userNavigated() {
        shownThisPage = 0
        lastClosed = nil
    }
}
