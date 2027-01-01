import Foundation

/// A tab group's color, Chrome's and Safari's palette (named, so a session
/// file says "blue", not an RGB value a page could pick).
public enum TabGroupColor: String, CaseIterable, Codable, Sendable {
    case grey, blue, red, yellow, green, pink, purple, cyan, orange

    public var menuTitle: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
}

/// Tab groups (Chrome, Edge, Firefox, Opera; Safari's tab groups are whole
/// sets of tabs instead): a named, colored run of tabs in a window. The
/// rules, kept here so they can be tested: a group's tabs are always next
/// to each other, a pinned tab is never in a group, and a group with no
/// tabs left is gone. `G` is whatever identifies a group (a UUID in the
/// app, an index in the session file).
public enum TabGroups {
    /// A group's name: as long as a few words (Chrome's is unlimited, then cut).
    public static let maxNameLength = 40

    /// A typed name, cleaned like a page title (no line breaks, bidi
    /// overrides or invisible characters); "" for none (the group is shown
    /// by its color alone, as in Chrome).
    public static func cleanName(_ raw: String?) -> String {
        PageTitle.clean(raw, maxLength: maxNameLength) ?? ""
    }

    /// The color for a new group: the first one no group in the window
    /// uses yet (in palette order), then round again.
    public static func nextColor(used: [TabGroupColor]) -> TabGroupColor {
        let all = TabGroupColor.allCases
        return all.first { !used.contains($0) } ?? all[used.count % all.count]
    }

    /// Each tab's group after any change, so the rules hold: groups not in
    /// `known` (closed, or from another window) are dropped, pinned tabs
    /// leave their group, and a group split in two keeps only its longest
    /// run (the first, on a tie): the other tabs leave it.
    public static func normalized<G: Hashable>(_ groups: [G?], pinned: [Bool], known: Set<G>) -> [G?] {
        var g = groups.enumerated().map { i, x -> G? in
            guard let x, known.contains(x), !(i < pinned.count && pinned[i]) else { return nil }
            return x
        }
        // The longest run of each group.
        var best: [G: (start: Int, length: Int)] = [:]
        for r in runs(g) where (best[r.group]?.length ?? 0) < r.end - r.start + 1 {
            best[r.group] = (r.start, r.end - r.start + 1)
        }
        for i in g.indices {
            guard let x = g[i], let b = best[x] else { continue }
            if i < b.start || i >= b.start + b.length { g[i] = nil }
        }
        return g
    }

    /// The runs of grouped tabs, in order: each group's first and last
    /// index (inclusive). A group split in two shows up twice.
    public static func runs<G: Hashable>(_ groups: [G?]) -> [(group: G, start: Int, end: Int)] {
        var out: [(group: G, start: Int, end: Int)] = []
        for (i, x) in groups.enumerated() {
            guard let x else { continue }
            if let last = out.last, last.group == x, last.end == i - 1 { out[out.count - 1].end = i } else { out.append((x, i, i)) }
        }
        return out
    }

    /// The group of a tab that has just moved (or arrived) to index `at`
    /// of `groups` (the final order; its own entry is ignored): between two
    /// tabs of one group, it joins that group (a run is never split); next
    /// to a tab of its own group, it stays in it; the only tab of its group
    /// takes the group along; anywhere else it leaves.
    public static func groupAfterMove<G: Hashable>(_ groups: [G?], at: Int, own: G?) -> G? {
        guard groups.indices.contains(at) else { return nil }
        let before = at > 0 ? groups[at - 1] : nil
        let after = at + 1 < groups.count ? groups[at + 1] : nil
        if let before, before == after { return before }
        if let own, own == before || own == after { return own }
        // A one-tab group moves with its tab (else moving it would delete the group).
        if let own, !groups.indices.contains(where: { $0 != at && groups[$0] == own }) { return own }
        return nil
    }

    /// The group of a tab a page just opened at `at` (a link in a new tab,
    /// ⌘-click, window.open), as in Chrome and Firefox: at the edge of its
    /// opener's group (`opener`, an index in the final order) or inside it,
    /// it joins that group, even at the seam with a neighbouring group
    /// (never the neighbour's, a Firefox bug). Anywhere else, or with no
    /// opener group, the usual rule (`groupAfterMove`): it joins a group
    /// only by landing between two of its tabs.
    public static func groupForOpened<G: Hashable>(_ groups: [G?], at: Int, opener: Int?) -> G? {
        guard groups.indices.contains(at) else { return nil }
        if let opener, opener != at, groups.indices.contains(opener), let own = groups[opener] {
            let before = at > 0 ? groups[at - 1] : nil
            let after = at + 1 < groups.count ? groups[at + 1] : nil
            if before == own || after == own { return own }
        }
        return groupAfterMove(groups, at: at, own: nil)
    }

    /// Where New Tab in Group puts its tab: right after the group's last
    /// tab (Chrome and Firefox), an index in the final order. Nil if the
    /// group has no tabs.
    public static func newTabPlace<G: Hashable>(_ groups: [G?], group: G) -> Int? {
        groups.lastIndex(of: group).map { $0 + 1 }
    }

    // MARK: Collapsed groups

    /// A tab's place as VoiceOver says it ("tab 3 of 5"), counting only the
    /// tabs shown (`hidden`: a collapsed group's hidden tabs are not in the
    /// strip). 1-based. A hidden tab (or `hidden` out of step) is counted
    /// among all tabs instead.
    public static func shownPlace(_ index: Int, hidden: [Bool]) -> (position: Int, count: Int) {
        guard hidden.indices.contains(index), !hidden[index] else { return (index + 1, max(hidden.count, index + 1)) }
        return (hidden[..<index].filter { !$0 }.count + 1, hidden.filter { !$0 }.count)
    }

    /// Which tabs a collapsed group hides: all of its tabs but the one in
    /// front (`current`), which stays shown after the chip until another
    /// tab comes to the front (as in Firefox 142; Chrome switches tabs
    /// instead, and opens a new one when the group was all there was).
    public static func hidden<G: Hashable>(_ groups: [G?], collapsed: Set<G>, current: Int?) -> [Bool] {
        groups.enumerated().map { i, g in
            guard let g, collapsed.contains(g) else { return false }
            return i != current
        }
    }

    /// ⌃Tab / ⌃⇧Tab: the next (`offset` 1) or previous (-1) tab that is
    /// shown, wrapping; a collapsed group's hidden tabs are skipped. Nil
    /// when no other tab is shown.
    public static func cycle(from current: Int, offset: Int, hidden: [Bool]) -> Int? {
        let n = hidden.count
        guard n > 0, (0..<n).contains(current), offset != 0 else { return nil }
        let step = offset > 0 ? 1 : -1
        var j = current
        for _ in 1..<max(n, 2) {
            j = ((j + step) % n + n) % n
            if j == current { return nil }
            if !hidden[j] { return j }
        }
        return nil
    }

    /// Move Tab Left / Right past a collapsed group: the tab goes over the
    /// whole hidden run at once (it never lands inside it, where it would
    /// join a group it can't be seen in). `to` is the place a plain step
    /// gives (`TabReorder.step`), an index in the final order; returns the
    /// place to use instead.
    public static func stepOverHidden(from index: Int, to: Int, hidden: [Bool]) -> Int {
        guard hidden.indices.contains(to), hidden[to], to != index else { return to }
        let step = to > index ? 1 : -1
        var j = to
        while hidden.indices.contains(j + step), hidden[j + step] { j += step }
        return j
    }

    /// A tab let go at `index` (a place among `groups`, the tabs it lands
    /// between, itself not included) never lands inside a collapsed group
    /// it isn't in: between two of its tabs it goes to the group's nearer
    /// edge (before the first tab, or after the last; after, on a tie).
    public static func outsideCollapsed<G: Hashable>(_ index: Int, groups: [G?], collapsed: Set<G>, own: G?) -> Int {
        guard index > 0, index < groups.count, let g = groups[index - 1], g == groups[index], collapsed.contains(g), g != own else {
            return index
        }
        var start = index - 1
        while start > 0, groups[start - 1] == g { start -= 1 }
        var end = index
        while end + 1 < groups.count, groups[end + 1] == g { end += 1 }
        return index - start < end + 1 - index ? start : end + 1
    }

    /// A closed tab's successor in front: the candidates (in the usual
    /// order) that are shown come first, so closing a tab doesn't open a
    /// collapsed group; a hidden one only when nothing else is left.
    /// `hidden` is for the tabs left after the close.
    public static func successor(candidates: [Int], hidden: [Bool]) -> Int? {
        let valid = candidates.filter { hidden.indices.contains($0) }
        return valid.first { !hidden[$0] } ?? valid.first
    }

    /// What a collapsed group's chip says: its name and how many tabs it
    /// holds ("Work · 3"), or only the count for a group without a name,
    /// so a closed group still says how much is in it.
    public static func collapsedLabel(name: String, count: Int) -> String {
        name.isEmpty ? "\(count)" : "\(name) · \(count)"
    }

    /// Move Group to New Window with the tab in front in it: the tab to
    /// show here first, never one of the group's (it would wake, then
    /// leave). The tab just after the group, else just before it, else
    /// any other; shown ones (not in a collapsed group) first. `hidden`:
    /// as if no tab were in front. Nil if the group is all there is.
    public static func frontAfterGroupLeaves<G: Hashable>(_ groups: [G?], group: G, hidden: [Bool]) -> Int? {
        guard let first = groups.firstIndex(of: group), let last = groups.lastIndex(of: group) else { return nil }
        let order = ([last + 1, first - 1] + Array(groups.indices)).filter { groups.indices.contains($0) && groups[$0] != group }
        return successor(candidates: order, hidden: hidden)
    }

    // MARK: Reopened tabs

    /// Where a reopened tab goes, back in the group it was closed from
    /// (`own`; Chrome does the same). `groups`: the window's tabs now,
    /// without it. `at`: its old place (an index among them). If `own`
    /// still has tabs, a place at the group's edge or inside it stays, and
    /// anywhere else goes to the group's nearer edge. If `own` is gone,
    /// the tab brings it back where it was, unless that is inside another
    /// group (a run is never split): then it goes to that group's nearer
    /// edge. With no `own`, the tab goes to `at` (it may join the group it
    /// lands inside, as any new tab does).
    public static func reopenPlace<G: Hashable>(_ groups: [G?], at: Int, own: G?) -> Int {
        let at = min(max(0, at), groups.count)
        guard let own else { return at }
        if let first = groups.firstIndex(of: own), let last = groups.lastIndex(of: own) {
            return min(max(at, first), last + 1)
        }
        guard at > 0, at < groups.count, let g = groups[at - 1], g == groups[at] else { return at }
        var start = at - 1
        while start > 0, groups[start - 1] == g { start -= 1 }
        var end = at
        while end + 1 < groups.count, groups[end + 1] == g { end += 1 }
        return at - start < end + 1 - at ? start : end + 1
    }

    /// How many closed tabs one ⇧⌘T brings back: the last one, or, when it
    /// was closed with Close Group, every tab closed with it (the newest
    /// entries sharing its `batch`). Chrome reopens a closed group whole
    /// too. `batches`: each closed tab's batch, oldest first.
    public static func reopenCount<B: Equatable>(batches: [B?]) -> Int {
        guard let last = batches.last else { return 0 }
        guard let last else { return 1 }
        return batches.reversed().prefix { $0 == last }.count
    }

    /// Where a tab goes to join `group`: right after the group's last tab
    /// (as Chrome's Add Tab to Group), as an index in the final order (the
    /// tab taken out first). Nil if the group has no tabs.
    public static func destinationToJoin<G: Hashable>(_ groups: [G?], moving index: Int, group: G) -> Int? {
        guard groups.indices.contains(index) else { return nil }
        var rest = groups
        rest.remove(at: index)
        guard let last = rest.lastIndex(of: group) else { return nil }
        return last + 1
    }
}
