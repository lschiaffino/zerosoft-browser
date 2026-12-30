import Foundation

/// Where a link the user clicks opens, from the modifier keys and the mouse
/// button, as in Safari and Chrome: ⌘-click or a middle click opens it in a
/// new tab behind the current one; add ⇧ to switch to it. Anything else
/// (a plain click, ⇧ or ⌥ alone, ⌃-click, which is a right-click) is the
/// page's own business.
public enum LinkClick {
    public enum Disposition: Equatable, Sendable {
        case asUsual
        case newTab(foreground: Bool)
    }

    /// `button` is `WKNavigationAction.buttonNumber`: WebKit reports the
    /// left button as 0 or 1, the right as 2 and the middle as 4.
    public static let middleButton = 4

    public static func disposition(command: Bool, shift: Bool, control: Bool, button: Int) -> Disposition {
        guard !control, command || button == middleButton else { return .asUsual }
        return .newTab(foreground: shift)
    }

    /// Whether a clicked link may be re-asked as a new tab: the user's own
    /// click (not a page script's synthetic one) on a web address, from the
    /// page's main frame, with GET. A server redirect stays where it is.
    public static func canOpenInNewTab(userClick: Bool, method: String?, fromMainFrame: Bool,
                                       isRedirect: Bool, target: URL?) -> Bool {
        guard userClick, fromMainFrame, !isRedirect, (method ?? "GET").uppercased() == "GET",
              let scheme = target?.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return false }
        return true
    }
}
