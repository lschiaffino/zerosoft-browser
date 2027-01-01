import Foundation

/// Page full screen (the Fullscreen API: a video player's full screen
/// button). WebKit requires a click; the browser adds a notice naming the
/// site (a full-screen page can draw a fake browser or a fake login), and
/// browser shortcuts leave full screen first, then do what they say, as in
/// Chrome.
public enum PageFullscreen {
    /// How long the notice stays before it fades.
    public static let noticeSeconds: Double = 4

    /// The notice's first line: the top page's site as the address bar
    /// shows it (an embedded YouTube player on news.example says
    /// news.example), or "This page" when it has no host.
    public static func noticeTitle(pageURL: URL?) -> String {
        guard let url = pageURL, let host = url.host, !host.isEmpty,
              ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return "This page is full screen" }
        return "\(HostDisplay.displayHost(host)) is full screen"
    }

    public static let noticeDetail = "Press Esc to exit full screen"

    /// How close to the top of the screen (points) the mouse brings the
    /// notice back, as in Chrome: whatever the page drew since, moving to
    /// where a real browser's bar would be says which site this is.
    public static let edgeZone: Double = 4

    /// The mouse just reached the top edge (it wasn't there on the last
    /// look, so resting there doesn't flash the notice over and over), the
    /// notice isn't up, and it went away at least a second ago.
    public static func showsNoticeAgain(mouseY: Double, screenTop: Double, wasAtEdge: Bool, noticeUp: Bool,
                                        secondsSinceShown: Double) -> Bool {
        let atEdge = mouseY >= screenTop - edgeZone
        return atEdge && !wasAtEdge && !noticeUp && secondsSinceShown >= noticeSeconds + 1
    }

    public static func isAtEdge(mouseY: Double, screenTop: Double) -> Bool { mouseY >= screenTop - edgeZone }

    /// Menu actions that stay inside the full-screen page (typing and the
    /// clipboard work there as anywhere). Every other browser shortcut
    /// leaves full screen first.
    public static let actionsInside: Set<String> = [
        "cut:", "copy:", "paste:", "pasteAsPlainText:", "pasteAndMatchStyle:", "selectAll:",
        "undo:", "redo:", "delete:",
        "startDictation:", "orderFrontCharacterPalette:",
        "terminate:", // quits either way; no need to animate out first
    ]

    public static func leavesFullscreenFirst(action: String?) -> Bool {
        guard let action else { return false }
        return !actionsInside.contains(action)
    }
}

/// Modifier keys a shortcut needs, independent of AppKit.
public struct ShortcutMods: OptionSet, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let command = ShortcutMods(rawValue: 1)
    public static let shift = ShortcutMods(rawValue: 2)
    public static let option = ShortcutMods(rawValue: 4)
    public static let control = ShortcutMods(rawValue: 8)
}

/// Does a key press match a menu item's key equivalent? As AppKit reads
/// them: an uppercase letter means Shift ("T" with ⌘ is ⇧⌘T); a shifted
/// symbol ("{") may come with or without Shift in the item's mask.
public enum MenuShortcut {
    public static func matches(keyEquivalent: String, mask: ShortcutMods, chars: String, mods: ShortcutMods) -> Bool {
        guard !keyEquivalent.isEmpty, !chars.isEmpty, !mask.isEmpty else { return false }
        let isLetter = keyEquivalent.unicodeScalars.allSatisfy { CharacterSet.letters.contains($0) }
        var need = mask
        if isLetter {
            if keyEquivalent != keyEquivalent.lowercased() { need.insert(.shift) }
            return keyEquivalent.lowercased() == chars.lowercased() && need == mods
        }
        // Symbols: the typed character already includes Shift ("{" is ⇧[).
        guard keyEquivalent == chars else { return false }
        return need == mods || need.union(.shift) == mods
    }
}
