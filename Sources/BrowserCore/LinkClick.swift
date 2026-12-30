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

    /// `switchToNewTabs` is Settings ▸ General ▸ Advanced ▸ "Switch to new
    /// tabs right away": the new tab comes to the front, and ⇧ keeps it
    /// behind instead (Safari's "make it active" and its ⇧ swap).
    public static func disposition(command: Bool, shift: Bool, control: Bool, button: Int,
                                   switchToNewTabs: Bool = false) -> Disposition {
        guard !control, command || button == middleButton else { return .asUsual }
        return .newTab(foreground: shift != switchToNewTabs)
    }

    /// ⌥-click (and nothing else held) with the left button: download the
    /// linked file instead of opening it, as in Safari and Chrome on the Mac.
    public static func downloads(command: Bool, shift: Bool, control: Bool, option: Bool, button: Int) -> Bool {
        option && !command && !shift && !control && (button == 0 || button == 1)
    }

    /// Whether `url` is on the origin (`WKSecurityOrigin`: port 0 = the
    /// scheme's default) of the page that has the link.
    public static func sameOrigin(scheme: String, host: String, port: Int, _ url: URL) -> Bool {
        func defaultPort(_ s: String) -> Int { s == "https" ? 443 : s == "http" ? 80 : -1 }
        let s = scheme.lowercased(), us = url.scheme?.lowercased() ?? ""
        guard !host.isEmpty, s == us, defaultPort(s) > 0 else { return false }
        return host.lowercased() == url.host?.lowercased() && (port != 0 ? port : defaultPort(s)) == (url.port ?? defaultPort(us))
    }

    /// Whether a clicked link may be re-asked as a new tab (or, ⌥-clicked,
    /// become a download): the user's own
    /// click (not a page script's synthetic one) on a web address, from the
    /// page's main frame, with GET. A server redirect stays where it is.
    public static func canOpenInNewTab(userClick: Bool, method: String?, fromMainFrame: Bool,
                                       isRedirect: Bool, target: URL?) -> Bool {
        guard userClick, fromMainFrame, !isRedirect, (method ?? "GET").uppercased() == "GET",
              let scheme = target?.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return false }
        return true
    }
}

/// The "open" part of a link's context menu, in place of WebKit's lone
/// "Open Link in New Window": New Tab and New Window as in Safari and
/// Chrome, and in a normal window New Private Window, Safari's ⌥ alternate
/// of New Window. Web addresses only: any other link keeps WebKit's menu.
public enum LinkMenu {
    public enum Item: Equatable, Sendable {
        case newTab
        case newWindow
        /// Shown while ⌥ is down, in place of New Window.
        case newPrivateWindow
    }

    public static func items(link: URL?, isPrivate: Bool) -> [Item] {
        guard let scheme = link?.scheme?.lowercased(), scheme == "http" || scheme == "https",
              link?.host?.isEmpty == false else { return [] }
        return isPrivate ? [.newTab, .newWindow] : [.newTab, .newWindow, .newPrivateWindow]
    }

    public static func title(_ item: Item) -> String {
        switch item {
        case .newTab: "Open Link in New Tab"
        case .newWindow: "Open Link in New Window"
        case .newPrivateWindow: "Open Link in New Private Window"
        }
    }
}

/// An image's context menu: Open Image in New Tab and New Window, as in
/// Safari, in place of WebKit's lone "Open Image in New Window" (which goes
/// through the pop-up path). Only for web images: a data: or blob: image
/// would open a blank tab (Firefox's bug), so it keeps WebKit's menu.
/// No private-window item: Safari has none for images either.
public enum ImageMenu {
    public static func items(image: URL?) -> [LinkMenu.Item] {
        guard let scheme = image?.scheme?.lowercased(), scheme == "http" || scheme == "https",
              image?.host?.isEmpty == false else { return [] }
        return [.newTab, .newWindow]
    }

    public static func title(_ item: LinkMenu.Item) -> String {
        switch item {
        case .newTab: "Open Image in New Tab"
        case .newWindow: "Open Image in New Window"
        case .newPrivateWindow: "Open Image in New Private Window"
        }
    }
}
