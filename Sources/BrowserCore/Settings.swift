import Foundation

/// The user's settings (Settings window, ⌘,), read from a `UserDefaults`.
/// The app passes `.standard`; tests pass a throwaway suite, so a test never
/// changes the real settings.
public enum BrowserSettings {
    public enum Key: String, CaseIterable, Sendable {
        case restoreSession, saveHistory, httpsOnly, tabSuspendMinutes, historyDays
    }

    // MARK: Print backgrounds

    /// Settings ▸ General ▸ "Print backgrounds", for Print… and Export as
    /// PDF…. Off unless
    /// the user turned it on, as in Safari and Chrome: background colours and
    /// images cost ink, and pages meant for paper set
    /// `print-color-adjust: exact` on what must print anyway.
    public static let printBackgroundsKey = "printBackgrounds"

    public static func printBackgrounds(in d: UserDefaults) -> Bool {
        d.object(forKey: printBackgroundsKey) as? Bool ?? false
    }

    public static func setPrintBackgrounds(_ on: Bool, in d: UserDefaults) {
        d.set(on, forKey: printBackgroundsKey)
    }

    // MARK: Switch to new tabs right away

    /// Settings ▸ General ▸ Advanced ▸ "Switch to new tabs right away": a
    /// link you ⌘-click or middle-click, and Open Link / Open Image in New
    /// Tab from a context menu, open in front instead of behind. Off unless
    /// the user turned it on, as in Safari ("When a new tab or window
    /// opens, make it active") and Firefox (`browser.tabs.loadInBackground`).
    public static let switchToNewTabsKey = "switchToNewTabs"

    public static func switchToNewTabs(in d: UserDefaults) -> Bool {
        d.object(forKey: switchToNewTabsKey) as? Bool ?? false
    }

    public static func setSwitchToNewTabs(_ on: Bool, in d: UserDefaults) {
        d.set(on, forKey: switchToNewTabsKey)
    }

    // MARK: Status bar

    /// View ▸ Hide / Show Status Bar (⌘/), as in Safari: the bubble that
    /// says where a hovered link goes. On unless the user hid it (Safari
    /// starts with it hidden; we show it, since "hover before you click" is
    /// the oldest anti-phishing advice there is).
    public static let statusBarKey = "showStatusBar"

    public static func showsStatusBar(in d: UserDefaults) -> Bool {
        d.object(forKey: statusBarKey) as? Bool ?? true
    }

    public static func setShowsStatusBar(_ on: Bool, in d: UserDefaults) {
        d.set(on, forKey: statusBarKey)
    }

    public static func statusBarMenuTitle(shown: Bool) -> String { shown ? "Hide Status Bar" : "Show Status Bar" }

    // MARK: Web Inspector

    /// Settings ▸ General ▸ Advanced ▸ "Allow Web Inspector": pages in
    /// normal windows can be inspected from Safari's Develop menu
    /// (`WKWebView.isInspectable`), as Safari's own "Show features for web
    /// developers". Off unless turned on: while on, any Web Inspector on
    /// this Mac can read and change the pages you open here.
    public static let webInspectorKey = "allowWebInspector"

    public static func allowsWebInspector(in d: UserDefaults) -> Bool {
        d.object(forKey: webInspectorKey) as? Bool ?? false
    }

    public static func setAllowsWebInspector(_ on: Bool, in d: UserDefaults) {
        d.set(on, forKey: webInspectorKey)
    }

    /// A tab's page is inspectable only with the setting on, and never in
    /// a private window (nothing of it should be reachable from outside).
    public static func pageIsInspectable(allowed: Bool, isPrivate: Bool) -> Bool { allowed && !isPrivate }

    // MARK: Auto-Play

    /// Settings ▸ General ▸ Auto-Play: what sites without their own choice
    /// in Site Info get (Safari's "When visiting other websites"). Stop
    /// Media with Sound unless changed; an unknown stored value reads as
    /// that too.
    public static let autoplayDefaultKey = "autoplayDefault"

    public static func autoplayDefault(in d: UserDefaults) -> AutoplayPolicy {
        // A number only: a stored Bool (YES bridges to 1) is not a choice.
        guard let n = d.object(forKey: autoplayDefaultKey) as? NSNumber,
              CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue == Double(n.intValue) else { return .default }
        return AutoplayPolicy(rawValue: n.intValue) ?? .default
    }

    public static func setAutoplayDefault(_ p: AutoplayPolicy, in d: UserDefaults) {
        d.set(p.rawValue, forKey: autoplayDefaultKey)
    }

    // MARK: Reader appearance

    /// The Reader "Aa" menu (and View ▸ Reader Appearance): theme and font.
    public static let readerThemeKey = "readerTheme"
    public static let readerFontKey = "readerFont"

    public static func readerAppearance(in d: UserDefaults) -> ReaderAppearance {
        ReaderAppearance(theme: d.string(forKey: readerThemeKey), font: d.string(forKey: readerFontKey))
    }

    public static func setReaderAppearance(_ a: ReaderAppearance, in d: UserDefaults) {
        d.set(a.theme.rawValue, forKey: readerThemeKey)
        d.set(a.font.rawValue, forKey: readerFontKey)
    }

    // MARK: Remove history items after…

    /// The choices offered, in days. The longest is history's own cap
    /// (`History.retentionDays`): nothing is kept longer.
    public static let historyDayChoices: [Int] = [1, 7, 14, 30, History.retentionDays]

    /// Days a page stays in history. Unset or unusable (not a whole number
    /// of at least one day) reads as the cap; longer is capped.
    public static func historyDays(in d: UserDefaults) -> Int {
        let raw = d.object(forKey: Key.historyDays.rawValue)
        let v: Double
        if let n = raw as? NSNumber {
            // A Bool is an NSNumber too: `-bool true` must not read as one day.
            guard CFGetTypeID(n) != CFBooleanGetTypeID() else { return History.retentionDays }
            v = n.doubleValue
        } else if let s = raw as? String, let i = Int(s.trimmingCharacters(in: .whitespaces)) {
            v = Double(i) // `defaults write ZeroBrowser historyDays 7` (no -int)
        } else {
            return History.retentionDays
        }
        guard v.isFinite, v >= 1, v.rounded() == v else { return History.retentionDays }
        return Int(min(v, Double(History.retentionDays)))
    }

    public static func setHistoryDays(_ days: Int, in d: UserDefaults) {
        d.set(days >= 1 ? min(days, History.retentionDays) : History.retentionDays, forKey: Key.historyDays.rawValue)
    }

    /// The menu for `current`: the standard choices, plus `current` (from
    /// `defaults write`) in order, shown as is.
    public static func historyDaysMenu(current: Int) -> [Int] {
        historyDayChoices.contains(current) ? historyDayChoices : (historyDayChoices + [current]).sorted()
    }

    public static func historyDaysTitle(_ days: Int) -> String {
        switch days {
        case 1: return "After one day"
        case 7: return "After one week"
        case 14: return "After two weeks"
        case 30: return "After one month"
        case 90: return "After three months"
        default: return "After \(days) days"
        }
    }

    /// On/off settings, all on unless the user turned them off.
    public static func isOn(_ key: Key, in d: UserDefaults) -> Bool {
        d.object(forKey: key.rawValue) as? Bool ?? true
    }

    public static func set(_ key: Key, _ on: Bool, in d: UserDefaults) {
        d.set(on, forKey: key.rawValue)
    }

    // MARK: Background tab sleep

    public static let defaultSleepMinutes: Double = 10
    /// The choices offered; 0 is "Never" (memory pressure still sleeps tabs).
    public static let sleepChoices: [Double] = [5, 10, 30, 60, 0]

    /// Idle minutes before a background tab sleeps; 0 = never. Anything
    /// unusable (negative, not a number, not finite) reads as the default.
    public static func sleepMinutes(in d: UserDefaults) -> Double {
        guard let n = d.object(forKey: Key.tabSuspendMinutes.rawValue) as? NSNumber else { return defaultSleepMinutes }
        let m = n.doubleValue
        guard m.isFinite, m >= 0 else { return defaultSleepMinutes }
        return m
    }

    public static func setSleepMinutes(_ m: Double, in d: UserDefaults) {
        d.set(m.isFinite && m >= 0 ? m : defaultSleepMinutes, forKey: Key.tabSuspendMinutes.rawValue)
    }

    /// The menu for `current`: the standard choices, plus `current` when it
    /// was set to something else (by `defaults write`), so it is shown as is
    /// rather than silently replaced.
    public static func sleepMenu(current: Double) -> [Double] {
        sleepChoices.contains(current) ? sleepChoices : (sleepChoices.filter { $0 != 0 } + [current]).sorted() + [0]
    }

    public static func sleepTitle(_ m: Double) -> String {
        if m <= 0 { return "Never" }
        if m >= 60, m.truncatingRemainder(dividingBy: 60) == 0 {
            let h = Int(m / 60)
            return h == 1 ? "After 1 hour" : "After \(h) hours"
        }
        let whole = m.rounded() == m
        let text = whole ? String(Int(m)) : String(format: "%.1f", m)
        return m == 1 ? "After 1 minute" : "After \(text) minutes"
    }
}
