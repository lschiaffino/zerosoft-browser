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
public struct CompileProgress: Equatable {
    /// How long the first pages wait for the rules at most. A first launch
    /// with new list files compiles in 6–14 s on an 8 GB Mac under load.
    public static let timeout: TimeInterval = 45

    public private(set) var pending: Set<String>
    /// Lists that hadn't answered when the time ran out, sorted.
    public private(set) var timedOut: [String] = []
    public private(set) var isFinished: Bool

    public init(_ names: [String]) {
        pending = Set(names)
        isFinished = pending.isEmpty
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

    /// The deadline passed. True if lists were still out: the caller
    /// finishes with the ones that are in.
    public mutating func timeOut() -> Bool {
        guard !isFinished else { return false }
        timedOut = pending.sorted()
        pending = []
        isFinished = true
        return true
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

    /// The start page's line once the rules are in.
    public static func summary(rules: Int, unfinished: [String]) -> String {
        guard !unfinished.isEmpty else {
            return "Tracker and ad blocking: \(rules) rules (starter list, EasyPrivacy and EasyList) compiled into WebKit"
        }
        return "Tracker and ad blocking: \(rules) rules compiled into WebKit. "
            + "\(list(unfinished.map(displayName))) didn't finish compiling and \(unfinished.count == 1 ? "is" : "are") off until the next launch"
    }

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
