import Foundation

/// The user's settings (Settings window, ⌘,), read from a `UserDefaults`.
/// The app passes `.standard`; tests pass a throwaway suite, so a test never
/// changes the real settings.
public enum BrowserSettings {
    public enum Key: String, CaseIterable, Sendable {
        case restoreSession, saveHistory, httpsOnly, tabSuspendMinutes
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
