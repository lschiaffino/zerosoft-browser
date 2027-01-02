import Foundation
import Testing
@testable import BrowserCore

/// Each test gets its own throwaway defaults suite, removed afterwards.
private func withSuite(_ body: (UserDefaults) -> Void) {
    let name = "zerosoft.settings-tests.\(UUID().uuidString)"
    let d = UserDefaults(suiteName: name)!
    body(d)
    d.removePersistentDomain(forName: name)
}

@Suite struct SettingsTests {
    @Test func switchesDefaultOnAndRoundTrip() {
        withSuite { d in
            for k in [BrowserSettings.Key.restoreSession, .saveHistory, .httpsOnly] {
                #expect(BrowserSettings.isOn(k, in: d), "\(k) defaults on")
                BrowserSettings.set(k, false, in: d)
                #expect(!BrowserSettings.isOn(k, in: d))
                // The same key the rest of the app (and `defaults write`) uses.
                #expect(d.object(forKey: k.rawValue) as? Bool == false)
                BrowserSettings.set(k, true, in: d)
                #expect(BrowserSettings.isOn(k, in: d))
            }
        }
    }

    @Test func aWrongTypeReadsAsDefault() {
        withSuite { d in
            d.set("no", forKey: "httpsOnly")
            #expect(BrowserSettings.isOn(.httpsOnly, in: d), "a string is not a Bool: HTTPS-Only stays on")
        }
    }

    @Test func printBackgroundsDefaultsOffAndRoundTrips() {
        withSuite { d in
            #expect(!BrowserSettings.printBackgrounds(in: d), "off unless turned on, like Safari and Chrome")
            BrowserSettings.setPrintBackgrounds(true, in: d)
            #expect(BrowserSettings.printBackgrounds(in: d))
            #expect(d.object(forKey: "printBackgrounds") as? Bool == true)
            BrowserSettings.setPrintBackgrounds(false, in: d)
            #expect(!BrowserSettings.printBackgrounds(in: d))
            d.set("yes", forKey: "printBackgrounds")
            #expect(!BrowserSettings.printBackgrounds(in: d), "a string is not a Bool: stays off")
        }
    }

    @Test func sleepMinutes() {
        withSuite { d in
            #expect(BrowserSettings.sleepMinutes(in: d) == 10)
            BrowserSettings.setSleepMinutes(30, in: d)
            #expect(BrowserSettings.sleepMinutes(in: d) == 30)
            BrowserSettings.setSleepMinutes(0, in: d)
            #expect(BrowserSettings.sleepMinutes(in: d) == 0)
            d.set(-5, forKey: "tabSuspendMinutes")
            #expect(BrowserSettings.sleepMinutes(in: d) == 10)
            d.set(Double.nan, forKey: "tabSuspendMinutes")
            #expect(BrowserSettings.sleepMinutes(in: d) == 10)
            d.set(7, forKey: "tabSuspendMinutes") // an Int, as from `defaults write -int`
            #expect(BrowserSettings.sleepMinutes(in: d) == 7)
            d.set("x", forKey: "tabSuspendMinutes")
            #expect(BrowserSettings.sleepMinutes(in: d) == 10)
            BrowserSettings.setSleepMinutes(-1, in: d)
            #expect(BrowserSettings.sleepMinutes(in: d) == 10, "never stores an unusable value")
        }
    }

    @Test func sleepMenuKeepsACustomValue() {
        #expect(BrowserSettings.sleepMenu(current: 10) == [5, 10, 30, 60, 0])
        #expect(BrowserSettings.sleepMenu(current: 0) == [5, 10, 30, 60, 0])
        #expect(BrowserSettings.sleepMenu(current: 7) == [5, 7, 10, 30, 60, 0])
        #expect(BrowserSettings.sleepMenu(current: 120) == [5, 10, 30, 60, 120, 0])
    }

    @Test func sleepTitles() {
        #expect(BrowserSettings.sleepTitle(0) == "Never")
        #expect(BrowserSettings.sleepTitle(1) == "After 1 minute")
        #expect(BrowserSettings.sleepTitle(5) == "After 5 minutes")
        #expect(BrowserSettings.sleepTitle(2.5) == "After 2.5 minutes")
        #expect(BrowserSettings.sleepTitle(60) == "After 1 hour")
        #expect(BrowserSettings.sleepTitle(120) == "After 2 hours")
        #expect(BrowserSettings.sleepTitle(90) == "After 90 minutes")
    }

    @Test func historyDays() {
        withSuite { d in
            #expect(BrowserSettings.historyDays(in: d) == 90, "unset reads as the cap")
            BrowserSettings.setHistoryDays(1, in: d)
            #expect(BrowserSettings.historyDays(in: d) == 1)
            #expect(d.object(forKey: "historyDays") as? Int == 1, "the key `defaults write` uses")
            BrowserSettings.setHistoryDays(400, in: d)
            #expect(BrowserSettings.historyDays(in: d) == 90, "never stored above the cap")
            BrowserSettings.setHistoryDays(0, in: d)
            #expect(BrowserSettings.historyDays(in: d) == 90, "never stores an unusable value")
            d.set(3, forKey: "historyDays")
            #expect(BrowserSettings.historyDays(in: d) == 3)
            d.set(365, forKey: "historyDays")
            #expect(BrowserSettings.historyDays(in: d) == 90, "longer is capped")
            d.set("7", forKey: "historyDays") // `defaults write` without -int
            #expect(BrowserSettings.historyDays(in: d) == 7)
            let bad: [Any] = [0, -2, 1.5, Double.nan, Double.infinity, "x", "1.5", "0", true]
            for b in bad {
                d.set(b, forKey: "historyDays")
                #expect(BrowserSettings.historyDays(in: d) == 90, "\(b) reads as the cap")
            }
        }
    }

    @Test func historyDaysMenuAndTitles() {
        #expect(BrowserSettings.historyDaysMenu(current: 90) == [1, 7, 14, 30, 90])
        #expect(BrowserSettings.historyDaysMenu(current: 3) == [1, 3, 7, 14, 30, 90])
        #expect(BrowserSettings.historyDayChoices.map(BrowserSettings.historyDaysTitle)
                == ["After one day", "After one week", "After two weeks", "After one month", "After three months"])
        #expect(BrowserSettings.historyDaysTitle(3) == "After 3 days")
    }
}

@Suite struct SwitchToNewTabsSettingTests {
    @Test func offUnlessTurnedOn() {
        let name = "switch-to-new-tabs-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        defer { d.removePersistentDomain(forName: name) }
        #expect(!BrowserSettings.switchToNewTabs(in: d))
        BrowserSettings.setSwitchToNewTabs(true, in: d)
        #expect(BrowserSettings.switchToNewTabs(in: d))
        BrowserSettings.setSwitchToNewTabs(false, in: d)
        #expect(!BrowserSettings.switchToNewTabs(in: d))
    }

    @Test func statusBarOnUnlessHidden() {
        let name = "status-bar-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        defer { d.removePersistentDomain(forName: name) }
        #expect(BrowserSettings.showsStatusBar(in: d))
        #expect(BrowserSettings.statusBarMenuTitle(shown: true) == "Hide Status Bar")
        BrowserSettings.setShowsStatusBar(false, in: d)
        #expect(!BrowserSettings.showsStatusBar(in: d))
        #expect(BrowserSettings.statusBarMenuTitle(shown: false) == "Show Status Bar")
        BrowserSettings.setShowsStatusBar(true, in: d)
        #expect(BrowserSettings.showsStatusBar(in: d))
    }

    @Test func webInspectorOffUnlessTurnedOnAndNeverPrivate() {
        let name = "web-inspector-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        defer { d.removePersistentDomain(forName: name) }
        #expect(!BrowserSettings.allowsWebInspector(in: d))
        BrowserSettings.setAllowsWebInspector(true, in: d)
        #expect(BrowserSettings.allowsWebInspector(in: d))
        #expect(BrowserSettings.pageIsInspectable(allowed: true, isPrivate: false))
        #expect(!BrowserSettings.pageIsInspectable(allowed: true, isPrivate: true))
        #expect(!BrowserSettings.pageIsInspectable(allowed: false, isPrivate: false))
        #expect(!BrowserSettings.pageIsInspectable(allowed: false, isPrivate: true))
        BrowserSettings.setAllowsWebInspector(false, in: d)
        #expect(!BrowserSettings.allowsWebInspector(in: d))
    }

    @Test func readerAppearanceRoundTrips() {
        withSuite { d in
            #expect(BrowserSettings.readerAppearance(in: d) == .default)
            BrowserSettings.setReaderAppearance(ReaderAppearance(theme: .sepia, font: .sans), in: d)
            #expect(BrowserSettings.readerAppearance(in: d) == ReaderAppearance(theme: .sepia, font: .sans))
            d.set("neon", forKey: BrowserSettings.readerThemeKey)
            #expect(BrowserSettings.readerAppearance(in: d).theme == .automatic)
            #expect(BrowserSettings.readerAppearance(in: d).font == .sans)
        }
    }
}
