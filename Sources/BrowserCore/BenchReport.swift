import Foundation

/// The one line `ZeroBrowser --bench N` prints for `scripts/bench.sh`.
/// Pure data so the format is unit-tested and stable across runs.
public struct BenchReport: Codable, Equatable, Sendable {
    public var tabs: Int
    public var loaded: Int
    public var suspended: Int
    public var startupMs: Int
    public var firstLoadMs: Int
    public var appPid: Int32
    public var webPids: [Int32]

    public init(tabs: Int, loaded: Int, suspended: Int = 0, startupMs: Int, firstLoadMs: Int, appPid: Int32, webPids: [Int32]) {
        self.tabs = tabs; self.loaded = loaded; self.suspended = suspended
        self.startupMs = startupMs; self.firstLoadMs = firstLoadMs
        self.appPid = appPid; self.webPids = webPids
    }

    public static let prefix = "bench: "

    /// `bench: {"appPid":…,"firstLoadMs":…,…}` with sorted keys, one line.
    public func line() -> String {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        let data = (try? enc.encode(self)) ?? Data("{}".utf8)
        return Self.prefix + String(decoding: data, as: UTF8.self)
    }

    public static func parse(_ line: String) -> BenchReport? {
        guard line.hasPrefix(prefix) else { return nil }
        return try? JSONDecoder().decode(BenchReport.self, from: Data(line.dropFirst(prefix.count).utf8))
    }
}
