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
