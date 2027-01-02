/// Where Return in the address bar opens what was typed, from the keys held,
/// as in Safari and Chrome on the Mac:
/// - Return: this tab;
/// - ⌘Return: a new tab behind this one (in front with "Switch to new tabs
///   right away"), as a ⌘-clicked link; ⇧⌘Return: the other way;
/// - ⌥Return: a new tab in front (Chrome's and Firefox's Alt+Enter);
/// - ⇧Return: a new window (Chrome), private from a private window;
/// - ⌃Return on a bare name: `www.<name>.com` in this tab (Chrome, Firefox).
/// Any other mix (⌃ on anything but a bare name, ⌥⇧, ⌘⌥) is a plain
/// Return, so a slip never opens something unexpected.
public enum AddressReturn {
    public enum Target: Equatable, Sendable {
        case currentTab
        case newTab(foreground: Bool)
        case newWindow
    }

    public static func target(command: Bool, shift: Bool, option: Bool, control: Bool,
                              switchToNewTabs: Bool = false) -> Target {
        switch (command, shift, option, control) {
        case (true, false, false, false): return .newTab(foreground: switchToNewTabs)
        case (true, true, false, false): return .newTab(foreground: !switchToNewTabs)
        case (false, false, true, false): return .newTab(foreground: true)
        case (false, true, false, false): return .newWindow
        default: return .currentTab
        }
    }

    public struct Keys: Equatable, Sendable {
        public let command, shift, option, control: Bool
        public init(command: Bool, shift: Bool, option: Bool, control: Bool) {
            self.command = command; self.shift = shift; self.option = option; self.control = control
        }
    }

    /// ⌃Return alone adds www. and .com to a bare name (Omnibox.dotCom),
    /// in this tab, as in Chrome and Firefox.
    public static func completesDotCom(_ k: Keys) -> Bool { k.control && !k.command && !k.shift && !k.option }

    /// Whether a new tab must come to the front anyway: a `user:password@`
    /// address asks first, and only the front tab can ask.
    public static func mustBeInFront(_ target: Target, hasUserInfo: Bool) -> Target {
        if case .newTab(false) = target, hasUserInfo { return .newTab(foreground: true) }
        return target
    }
}
