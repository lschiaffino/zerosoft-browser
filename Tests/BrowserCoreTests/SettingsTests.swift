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
}
