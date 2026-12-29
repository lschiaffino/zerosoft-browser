import Foundation

/// The blocker's rule lists while they compile, and the watchdog that stops
/// web pages from waiting on them forever. Pages wait for the rules (so
/// nothing loads unblocked), but if WebKit's compiler never answers for a
/// list (a hung `compileContentRuleList`, a stuck lookup) every tab would
/// wait with it. After `timeout` the lists still out are left off for this
/// launch, pages load with the lists that are in, and the start page and
/// the shield say which ones are missing. A list that answers late is not
/// added halfway through (tabs would block differently); it's in the store
/// for the next launch.
///
/// The starter list is never timed out: it carries the rules that block
/// loads at `user:pw@` addresses, protection that must not quietly turn
/// off. Pages keep waiting for it (it's small; a hang there is a fault).
public struct CompileProgress: Equatable {
    /// How long the first pages wait for the rules at most. A first launch
    /// with new list files compiles in 6–14 s on an 8 GB Mac under load.
    public static let timeout: TimeInterval = 45

    public private(set) var pending: Set<String>
    /// Lists that hadn't answered when the time ran out, sorted.
    public private(set) var timedOut: [String] = []
    public private(set) var isFinished: Bool
    /// Lists pages always wait for, deadline or not.
    public let required: Set<String>

    public init(_ names: [String], required: Set<String> = ["starter"]) {
        pending = Set(names)
        isFinished = pending.isEmpty
        self.required = required
    }

    /// Whether `name` may still be added to the rules (it's awaited).
    public func awaits(_ name: String) -> Bool { !isFinished && pending.contains(name) }

    /// A list answered (compiled, found in the store, failed or skipped).
    /// True only when that was the last one: the caller attaches the rules
    /// and lets the waiting pages go. Unknown, repeated and late answers
    /// change nothing.
    public mutating func done(_ name: String) -> Bool {
        guard awaits(name) else { return false }
        pending.remove(name)
        if pending.isEmpty { isFinished = true; return true }
        return false
    }

    /// The deadline passed: the lists still out, except required ones,
    /// are left out. True if that finished the set (the caller attaches
    /// the rules that are in); false if nothing was out, or a required
    /// list still is (then its own answer finishes the set).
    public mutating func timeOut() -> Bool {
        guard !isFinished, timedOut.isEmpty else { return false }
        timedOut = pending.subtracting(required).sorted()
        pending.formIntersection(required)
        if pending.isEmpty { isFinished = true; return true }
        return false
    }

    /// A list's name as people know it.
    public static func displayName(_ list: String) -> String {
        switch list {
        case "starter": return "the starter list"
        case "easyprivacy": return "EasyPrivacy"
        case "easylist": return "EasyList"
        case "easylist-hiding": return "EasyList element hiding"
        case "easylist-generic": return "EasyList generic element hiding"
        default: return list
        }
    }

    /// The start page's line once the rules are in: lists that timed out
    /// (`unfinished`) and that failed are named, so it never reads as
    /// "everything is on" when it isn't.
    public static func summary(rules: Int, unfinished: [String], failed: [String] = []) -> String {
        guard !unfinished.isEmpty || !failed.isEmpty else {
            return "Tracker and ad blocking: \(rules) rules (starter list, EasyPrivacy and EasyList) compiled into WebKit"
        }
        var text = "Tracker and ad blocking: \(rules) rules compiled into WebKit."
        if !unfinished.isEmpty {
            text += " \(list(unfinished.map(displayName))) didn't finish compiling and \(unfinished.count == 1 ? "is" : "are") off until the next launch."
        }
        if !failed.isEmpty {
            text += " \(list(failed.map(displayName))) couldn't be compiled (or hung on earlier launches) and \(failed.count == 1 ? "is" : "are") off."
        }
        return text
    }

    /// Timeouts in a row per list (by store identifier), kept across
    /// launches: a list that hangs `maxTimeouts` launches in a row is
    /// skipped like one that failed to compile, so every launch doesn't
    /// wait the full deadline. Returns the new counts.
    public static let maxTimeouts = 3
    public static func countingTimeouts(_ counts: [String: Int], timedOut ids: [String]) -> [String: Int] {
        var out = counts
        for id in ids { out[id, default: 0] += 1 }
        // Bounded: identifiers change with every list update.
        if out.count > 16 { out = Dictionary(uniqueKeysWithValues: out.sorted { $0.key < $1.key }.suffix(16).map { ($0.key, $0.value) }) }
        return out
    }

    /// The start page's line while pages wait past the deadline for the
    /// starter list (it is never left out).
    public static let starterStuckText = "Tracker and ad blocking: its starter list hasn't compiled. "
        + "Web pages keep waiting for it, because it blocks addresses with a hidden user name. Quit and reopen the browser to try again"

    /// The shield's tooltip addition when lists are missing ("" when none).
    public static func shieldNote(unfinished: [String]) -> String {
        guard !unfinished.isEmpty else { return "" }
        return " \(list(unfinished.map(displayName))) didn't finish compiling: off until the next launch."
    }

    private static func list(_ names: [String]) -> String {
        guard names.count > 1 else { return names.first.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? "" }
        let text = names.dropLast().joined(separator: ", ") + " and " + names.last!
        return text.prefix(1).uppercased() + text.dropFirst()
    }
}
