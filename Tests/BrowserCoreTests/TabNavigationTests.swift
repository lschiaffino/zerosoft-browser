import Testing
@testable import BrowserCore

@Suite struct TabNavigationTests {
    @Test func digitsSelectTabsAndNineIsLast() {
        #expect(TabNavigation.index(forDigit: 1, count: 3) == 0)
        #expect(TabNavigation.index(forDigit: 3, count: 3) == 2)
        #expect(TabNavigation.index(forDigit: 4, count: 3) == nil)
        #expect(TabNavigation.index(forDigit: 9, count: 3) == 2)
        #expect(TabNavigation.index(forDigit: 9, count: 12) == 11)
        #expect(TabNavigation.index(forDigit: 8, count: 12) == 7)
        #expect(TabNavigation.index(forDigit: 0, count: 3) == nil)
        #expect(TabNavigation.index(forDigit: 1, count: 0) == nil)
    }

    @Test func nextAndPreviousWrap() {
        #expect(TabNavigation.index(from: 2, offset: 1, count: 3) == 0)
        #expect(TabNavigation.index(from: 0, offset: -1, count: 3) == 2)
        #expect(TabNavigation.index(from: 1, offset: 1, count: 3) == 2)
        #expect(TabNavigation.index(from: 0, offset: 1, count: 1) == 0)
        #expect(TabNavigation.index(from: 5, offset: 1, count: 3) == nil)
    }

    @Test func digitsByKeyCodeWorkOnAnyLayout() {
        #expect(TabNavigation.digit(forKeyCode: 18) == 1)
        #expect(TabNavigation.digit(forKeyCode: 23) == 5)
        #expect(TabNavigation.digit(forKeyCode: 25) == 9)
        #expect(TabNavigation.digit(forKeyCode: 29) == nil) // 0
        #expect(TabNavigation.digit(forKeyCode: 0) == nil)  // A
    }

    @Test func closedTabStackIsLIFOAndCapped() {
        var s = ClosedTabStack<String>(limit: 2)
        s.push("a"); s.push("b"); s.push("c")
        #expect(s.entries == ["b", "c"])
        #expect(s.pop() == "c")
        #expect(s.pop() == "b")
        #expect(s.pop() == nil)
        #expect(s.isEmpty)
    }
}

@Suite struct AddressBarStateTests {
    @Test func followsPageWhileNotEditing() {
        var a = AddressBarState()
        a.pageURLChanged("https://example.com/")
        #expect(a.text == "https://example.com/")
    }

    @Test func userTextWinsUntilReset() {
        var a = AddressBarState()
        a.pageURLChanged("https://a.test/")
        a.userTyped("my sear")
        a.pageURLChanged("https://a.test/redirected") // page keeps loading
        #expect(a.text == "my sear")
        a.reset(to: "https://b.test/") // tab switch / Escape / Return
        #expect(a.text == "https://b.test/")
        #expect(!a.userIsEditing)
        a.pageURLChanged("https://b.test/next")
        #expect(a.text == "https://b.test/next")
    }

    @Test func typedTextIsDroppedWhenFocusLeavesSoNavigationsShowTheRealURL() {
        // Type "bank.com", click into the page without Return, page navigates away.
        var a = AddressBarState()
        a.pageURLChanged("https://news.test/")
        a.userTyped("bank.com")
        a.reset(to: "https://news.test/") // controlTextDidEndEditing
        a.pageURLChanged("https://evil.test/")
        #expect(a.text == "https://evil.test/")
    }

    @Test func focusAloneDoesNotFreezeTheBar() {
        // The bug this fixes: a focused-but-untouched field never updated.
        var a = AddressBarState()
        a.pageURLChanged(nil)
        a.pageURLChanged("https://c.test/")
        #expect(a.text == "https://c.test/")
    }
}
