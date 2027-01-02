import Testing
@testable import BrowserCore

@Suite struct AddressReturnTests {
    private func t(_ cmd: Bool = false, _ shift: Bool = false, _ opt: Bool = false, _ ctrl: Bool = false, switching: Bool = false) -> AddressReturn.Target {
        AddressReturn.target(command: cmd, shift: shift, option: opt, control: ctrl, switchToNewTabs: switching)
    }

    @Test func returnAloneStaysInTheTab() {
        #expect(t() == .currentTab)
    }

    @Test func commandOpensATabLikeACommandClick() {
        #expect(t(true) == .newTab(foreground: false))
        #expect(t(true, true) == .newTab(foreground: true))
        // "Switch to new tabs right away" swaps them, as for links.
        #expect(t(true, switching: true) == .newTab(foreground: true))
        #expect(t(true, true, switching: true) == .newTab(foreground: false))
    }

    @Test func optionAndShiftAsInChrome() {
        #expect(t(false, false, true) == .newTab(foreground: true))
        #expect(t(false, false, true, switching: true) == .newTab(foreground: true))
        #expect(t(false, true) == .newWindow)
    }

    @Test func otherMixesArePlainReturn() {
        #expect(t(false, false, false, true) == .currentTab) // ⌃
        #expect(t(true, false, false, true) == .currentTab) // ⌃⌘
        #expect(t(true, false, true) == .currentTab) // ⌘⌥
        #expect(t(false, true, true) == .currentTab) // ⌥⇧
        #expect(t(true, true, true, true) == .currentTab)
    }

    @Test func userInfoAddressesAskInFront() {
        #expect(AddressReturn.mustBeInFront(.newTab(foreground: false), hasUserInfo: true) == .newTab(foreground: true))
        #expect(AddressReturn.mustBeInFront(.newTab(foreground: false), hasUserInfo: false) == .newTab(foreground: false))
        #expect(AddressReturn.mustBeInFront(.newWindow, hasUserInfo: true) == .newWindow)
        #expect(AddressReturn.mustBeInFront(.currentTab, hasUserInfo: true) == .currentTab)
    }
}
