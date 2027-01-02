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

    @Test func controlReturnCompletesABareName() {
        #expect(Omnibox.dotCom("example")?.absoluteString == "https://www.example.com/")
        #expect(Omnibox.dotCom("  Example ")?.absoluteString == "https://www.example.com/")
        #expect(Omnibox.dotCom("example/docs?x=1#top")?.absoluteString == "https://www.example.com/docs?x=1#top")
        #expect(Omnibox.dotCom("example?q=1")?.absoluteString == "https://www.example.com/?q=1")
        #expect(Omnibox.dotCom("my-site2")?.absoluteString == "https://www.my-site2.com/")
    }

    @Test func controlReturnLeavesEverythingElse() {
        for s in ["example.org", "www.example", "two words", "https://example", "example:8080", "localhost:3000",
                  "1234", "-example", "example-", "\u{0430}pple", "münchen", "", "  ", "/path", "user@example",
                  "example/a b", String(repeating: "a", count: 64), "xn--80ak6aa92e", "XN--pple-43d"] {
            #expect(Omnibox.dotCom(s) == nil, "\(s)")
        }
    }

    @Test func onlyControlAloneCompletes() {
        let k = { (c: Bool, s: Bool, o: Bool, ctl: Bool) in AddressReturn.Keys(command: c, shift: s, option: o, control: ctl) }
        #expect(AddressReturn.completesDotCom(k(false, false, false, true)))
        #expect(!AddressReturn.completesDotCom(k(false, false, false, false)))
        #expect(!AddressReturn.completesDotCom(k(true, false, false, true)))
        #expect(!AddressReturn.completesDotCom(k(false, true, false, true)))
        #expect(!AddressReturn.completesDotCom(k(false, false, true, true)))
    }

    @Test func userInfoAddressesAskInFront() {
        #expect(AddressReturn.mustBeInFront(.newTab(foreground: false), hasUserInfo: true) == .newTab(foreground: true))
        #expect(AddressReturn.mustBeInFront(.newTab(foreground: false), hasUserInfo: false) == .newTab(foreground: false))
        #expect(AddressReturn.mustBeInFront(.newWindow, hasUserInfo: true) == .newWindow)
        #expect(AddressReturn.mustBeInFront(.currentTab, hasUserInfo: true) == .currentTab)
    }
}
