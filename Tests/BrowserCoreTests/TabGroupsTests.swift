import Foundation
import Testing
@testable import BrowserCore

@Suite struct TabGroupsTests {
    typealias G = TabGroups

    @Test func namesAreCleanedAndCapped() {
        #expect(G.cleanName("  Work \n stuff ") == "Work stuff")
        #expect(G.cleanName("Evil\u{202E}name") == "Evil name", "no right-to-left override (a space, as in page titles)")
        #expect(G.cleanName(nil) == "")
        #expect(G.cleanName("\u{200B}\u{200B}") == "", "nothing visible: no name")
        #expect(G.cleanName(String(repeating: "a", count: 200)).count <= G.maxNameLength)
    }

    @Test func newGroupsTakeUnusedColorsFirst() {
        #expect(G.nextColor(used: []) == .grey)
        #expect(G.nextColor(used: [.grey, .blue]) == .red)
        #expect(G.nextColor(used: [.blue]) == .grey, "the first one free, in palette order")
        // All used: round again.
        let all = TabGroupColor.allCases
        #expect(G.nextColor(used: all) == all[0])
        #expect(G.nextColor(used: all + [.grey]) == all[1])
    }

    @Test func normalizedKeepsTheRules() {
        let a = "a", b = "b"
        // Pinned tabs leave their group; unknown groups are dropped.
        #expect(G.normalized([a, a, b], pinned: [true, false, false], known: [a]) == [nil, a, nil])
        // A split group keeps its longest run.
        #expect(G.normalized([a, nil, a, a, b], pinned: [false, false, false, false, false], known: [a, b]) == [nil, nil, a, a, b])
        // On a tie, the first run.
        #expect(G.normalized([a, b, a], pinned: [false, false, false], known: [a, b]) == [a, b, nil])
        // Already fine: unchanged.
        #expect(G.normalized([nil, a, a, b, b, nil], pinned: Array(repeating: false, count: 6), known: [a, b]) == [nil, a, a, b, b, nil])
        // A short pinned array (a stale count) doesn't crash.
        #expect(G.normalized([a, a], pinned: [], known: [a]) == [a, a])
    }

    @Test func runsAreOnePerContiguousStretch() {
        let groups: [String?] = ["a", "a", nil, "b", "a"]
        let r = G.runs(groups)
        let names = r.map { $0.group }, starts = r.map { $0.start }, ends = r.map { $0.end }
        #expect(names == ["a", "b", "a"])
        #expect(starts == [0, 3, 4])
        #expect(ends == [1, 3, 4])
        let none: [String?] = []
        #expect(G.runs(none).count == 0)
    }

    @Test func aMovedTabJoinsOnlyInsideAGroup() {
        let a = "a", b = "b"
        // Between two tabs of a: joins a, whatever it had.
        #expect(G.groupAfterMove([a, nil, a], at: 1, own: nil) == a)
        #expect(G.groupAfterMove([a, b, a], at: 1, own: b) == a)
        // Next to its own group: stays.
        #expect(G.groupAfterMove([a, a, nil], at: 1, own: a) == a)
        #expect(G.groupAfterMove([nil, a, a], at: 1, own: a) == a)
        // At a group's edge, not its own: in none.
        #expect(G.groupAfterMove([a, nil, nil], at: 1, own: nil) == nil)
        #expect(G.groupAfterMove([a, b, nil, b], at: 1, own: b) == nil, "passing a group, a tab from another doesn't stay in either")
        // Ends of the list.
        #expect(G.groupAfterMove([nil, a], at: 0, own: a) == a)
        #expect(G.groupAfterMove([a, nil], at: 1, own: nil) == nil)
        #expect(G.groupAfterMove([a], at: 3, own: a) == nil, "out of range")
        // The only tab of its group: the group goes with it, wherever it lands...
        #expect(G.groupAfterMove([nil, b, nil], at: 1, own: b) == b)
        #expect(G.groupAfterMove([nil, nil, b, nil], at: 2, own: b) == b)
        // ...except into the middle of another group.
        #expect(G.groupAfterMove([a, b, a], at: 1, own: b) == a)
        // Not alone: the usual rule.
        #expect(G.groupAfterMove([b, nil, nil, b], at: 3, own: b) == nil)
    }

    @Test func joiningGoesToTheGroupsEnd() {
        let a = "a"
        // Tab 4 joins a (tabs 1-2): it goes to index 3.
        #expect(G.destinationToJoin([nil, a, a, nil, nil], moving: 4, group: a) == 3)
        // From before the group: the group shifts left, still right after its last tab.
        #expect(G.destinationToJoin([nil, a, a, nil], moving: 0, group: a) == 2)
        #expect(G.destinationToJoin([nil, nil], moving: 0, group: a) == nil, "no such group")
        #expect(G.destinationToJoin([a], moving: 5, group: a) == nil)
    }

    // MARK: Session file

    private func entry(_ n: Int, pinned: Bool = false, group: Int? = nil) -> SessionSnapshot.TabEntry {
        SessionSnapshot.TabEntry(url: "https://example.com/\(n)", title: "Tab \(n)", pinned: pinned, group: group)
    }

    @Test func groupsRoundTripThroughTheFile() throws {
        let groups = [SessionSnapshot.GroupEntry(name: "Work", color: .blue), SessionSnapshot.GroupEntry(name: "", color: .green)]
        let w = SessionSnapshot.Window(tabs: [entry(0), entry(1, group: 0), entry(2, group: 0), entry(3, group: 1)], selected: 1, groups: groups)
        let back = try #require(SessionSnapshot.decode(try SessionSnapshot(windows: [w]).encoded())?.windows.first)
        #expect(back.groups == groups)
        #expect(back.tabs.map(\.group) == [nil, 0, 0, 1])
        #expect(back.selected == 1)
    }

    @Test func aFileWithoutGroupsStillReads() throws {
        let json = #"{"version":1,"windows":[{"tabs":[{"url":"https://example.com/"}],"selected":0}]}"#
        let s = try #require(SessionSnapshot.decode(Data(json.utf8)))
        #expect(s.windows.first?.groups == nil && s.windows.first?.tabs.first?.group == nil)
        // And a window with no groups writes none (the file stays as before).
        let out = try String(decoding: SessionSnapshot(windows: [SessionSnapshot.Window(tabs: [entry(0)], selected: 0)]).encoded(), as: UTF8.self)
        #expect(!out.contains("group"))
    }

    @Test func anEditedFileIsCheckedNotTrusted() throws {
        // Out-of-range index, wrong types, unknown color, a pinned tab in a
        // group, a split group, bidi in a name, an unused group.
        let json = #"""
        {"version":1,"windows":[{"selected":0,
          "groups":[{"name":"A\u202Eb","color":"ultraviolet"},{"name":"Unused","color":"red"},{"name":"C","color":"cyan"}],
          "tabs":[
            {"url":"https://example.com/0","group":0,"pinned":true},
            {"url":"https://example.com/1","group":0},
            {"url":"https://example.com/2","group":2},
            {"url":"https://example.com/3","group":0},
            {"url":"https://example.com/4","group":0},
            {"url":"https://example.com/5","group":9},
            {"url":"https://example.com/6","group":"x"}
          ]}]}
        """#
        let w = try #require(SessionSnapshot.decode(Data(json.utf8))?.windows.first)
        // Pinned: in none. Group 0 split (1 | 3,4): its longer run keeps it.
        // 5 (no such group) and 6 (not a number): in none. "Unused" dropped, the rest renumbered.
        #expect(w.tabs.map(\.group) == [nil, nil, 0, 1, 1, nil, nil])
        #expect(w.groups?.map(\.name) == ["C", "A b"])
        #expect(w.groups?.map(\.color) == [.cyan, .grey], "an unknown color reads as grey")
    }

    @Test func groupsThatCantBeReadAreDroppedNotTheSession() throws {
        let json = #"{"version":1,"windows":[{"tabs":[{"url":"https://example.com/","group":0}],"selected":0,"groups":"nope"}]}"#
        let w = try #require(SessionSnapshot.decode(Data(json.utf8))?.windows.first)
        #expect(w.tabs.count == 1 && w.tabs[0].group == nil && w.groups == nil)
    }

    @Test func writingDropsTabsThatArentKeptAndTheirEmptyGroups() {
        let groups = [SessionSnapshot.GroupEntry(name: "Gone", color: .red), SessionSnapshot.GroupEntry(name: "Kept", color: .blue)]
        let w = SessionSnapshot.window(tabs: [
            (URL(string: "about:blank"), "start", false, 0), // not persistable: its group is left empty
            (URL(string: "https://example.com/a"), "a", false, 1),
            (URL(string: "https://example.com/b"), "b", false, nil),
        ], selected: 1, groups: groups)
        #expect(w.groups?.map(\.name) == ["Kept"])
        #expect(w.tabs.map(\.group) == [0, nil])
    }
}
