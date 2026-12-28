import Foundation

/// Per-site page zoom (⌘+ / ⌘− / ⌘0), remembered on this Mac only.
///
/// A list of zoomed sites is a list of sites you visited, so it is treated
/// as history: kept only while history is on, cleared by Clear History
/// (same time range), capped, and written 0600 next to the history file.
/// Chrome and Firefox keep zoom levels in site settings that survive a
/// history clear. Pure data, no UI or file I/O.
public struct SiteZoom: Equatable, Sendable {
    public static let currentVersion = 1
    /// Chrome's steps; 100% is the default and is never stored.
    public static let levels: [Double] = [0.5, 0.67, 0.75, 0.8, 0.9, 1.0, 1.1, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0]
    public static var minFactor: Double { levels.first! }
    public static var maxFactor: Double { levels.last! }
    /// Oldest change is dropped past this.
    public static let maxSites = 1000
    /// Larger files are refused before parsing (1000 sites ≈ 100 KB).
    public static let maxFileBytes = 512 * 1024
    static let maxKeyLength = 300

    public struct Entry: Codable, Equatable, Sendable {
        public var factor: Double
        public var changed: Date
    }

    public private(set) var sites: [String: Entry] = [:]

    public init() {}

    /// The site a URL's zoom belongs to: lowercased host, "www." dropped,
    /// explicit port kept. nil for anything but http(s) with a host (the
    /// start page, `file:`, `data:` are zoomed per tab and never saved).
    public static func siteKey(_ url: URL?) -> String? {
        guard let url, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              var host = url.host?.lowercased(), !host.isEmpty else { return nil }
        if host.hasPrefix("www."), host.count > 4 { host.removeFirst(4) }
        // IPv6 literals keep their brackets, so the key parses back as a URL.
        if host.contains(":"), !host.hasPrefix("[") { host = "[\(host)]" }
        if let port = url.port { host += ":\(port)" }
        guard host.utf8.count <= maxKeyLength else { return nil }
        return host
    }

    /// The next level up (`by` > 0) or down from `factor`, clamped to the
    /// range. A factor between levels moves to the nearest level that way.
    public static func step(from factor: Double, by: Int) -> Double {
        let f = clamp(factor)
        if by > 0 { return levels.first { $0 > f + 0.001 } ?? maxFactor }
        if by < 0 { return levels.last { $0 < f - 0.001 } ?? minFactor }
        return f
    }

    /// Finite and within range; anything else is 100%.
    public static func clamp(_ factor: Double) -> Double {
        guard factor.isFinite else { return 1 }
        return min(max(factor, minFactor), maxFactor)
    }

    public static func isDefault(_ factor: Double) -> Bool { abs(factor - 1) < 0.001 }

    /// "125%".
    public static func percent(_ factor: Double) -> String { "\(Int((clamp(factor) * 100).rounded()))%" }

    public func factor(for url: URL?) -> Double {
        guard let key = Self.siteKey(url) else { return 1 }
        return sites[key]?.factor ?? 1
    }

    /// Remembers `factor` for the URL's site (100% forgets it). Returns
    /// whether anything changed; URLs without a site are ignored.
    @discardableResult
    public mutating func set(_ factor: Double, for url: URL?, at date: Date) -> Bool {
        guard let key = Self.siteKey(url) else { return false }
        let f = Self.clamp(factor)
        if Self.isDefault(f) { return sites.removeValue(forKey: key) != nil }
        if sites[key]?.factor == f { sites[key]?.changed = date; return false }
        sites[key] = Entry(factor: f, changed: date)
        trim()
        return true
    }

    /// Clear History for a range: settings made since `date` go.
    public mutating func removeChanges(since date: Date) { sites = sites.filter { $0.value.changed < date } }

    public mutating func removeAll() { sites = [:] }

    /// Like history's pages: a site not visited (or zoomed) for `days`
    /// (history's setting, at most `History.retentionDays`) is forgotten.
    /// Returns true if anything was.
    @discardableResult
    public mutating func expire(now: Date, keepingDays days: Int = History.retentionDays) -> Bool {
        let cutoff = History.cutoff(now: now, keepingDays: days)
        let before = sites.count
        sites = sites.filter { $0.value.changed >= cutoff }
        return sites.count != before
    }

    /// A visit to a zoomed site keeps its zoom from expiring. Returns true
    /// when the stored date moved: at most once an hour, so visits don't
    /// rewrite the file every time, yet a site visited within the shortest
    /// period ("after one day") never loses its zoom.
    @discardableResult
    public mutating func touch(_ url: URL?, at date: Date) -> Bool {
        guard let key = Self.siteKey(url), let e = sites[key], date.timeIntervalSince(e.changed) > Self.touchInterval else { return false }
        sites[key]?.changed = date
        return true
    }

    public static let touchInterval: TimeInterval = 3600

    /// Sites whose zoom a period of `days` would remove now.
    public func countChanged(before cutoff: Date) -> Int {
        sites.values.reduce(0) { $0 + ($1.changed < cutoff ? 1 : 0) }
    }

    public var isEmpty: Bool { sites.isEmpty }

    private mutating func trim() {
        guard sites.count > Self.maxSites else { return }
        let drop = sites.sorted { $0.value.changed < $1.value.changed }.prefix(sites.count - Self.maxSites)
        for (k, _) in drop { sites.removeValue(forKey: k) }
    }

    // MARK: File

    private struct File: Codable {
        var version: Int
        var sites: [String: Entry]
    }

    public func encoded() throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        enc.dateEncodingStrategy = .secondsSince1970
        return try enc.encode(File(version: Self.currentVersion, sites: sites))
    }

    /// nil for an unreadable, oversized or newer file. Entries that are not
    /// a valid site and level are dropped (the file is ours, but a bad value
    /// must never reach the web view).
    public static func decode(_ data: Data, now: Date = Date()) -> SiteZoom? {
        guard data.count <= maxFileBytes else { return nil }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .secondsSince1970
        guard let file = try? dec.decode(File.self, from: data), file.version >= 1, file.version <= currentVersion else { return nil }
        var z = SiteZoom()
        for (key, e) in file.sites {
            guard e.factor.isFinite, e.factor >= minFactor, e.factor <= maxFactor, !isDefault(e.factor),
                  let url = URL(string: "https://\(key)/"), siteKey(url) == key else { continue }
            z.sites[key] = Entry(factor: e.factor, changed: min(e.changed, now))
        }
        z.trim()
        return z
    }
}

/// Which zoom shortcut a key press is, like Safari and Chrome: ⌘= or ⌘+
/// (with or without ⇧, so layouts where + is its own key work), ⌘−, ⌘0,
/// and the keypad's + − 0. By character, so it follows the layout; the
/// US key positions only when the layout types non-Latin characters.
public enum ZoomKey: Equatable, Sendable {
    case zoomIn, zoomOut, actualSize

    /// `command`/`shift`: those modifiers are down; `other`: ⌃ or ⌥ is down.
    public static func match(characters: String?, keyCode: UInt16, command: Bool, shift: Bool, other: Bool) -> ZoomKey? {
        guard command, !other else { return nil }
        // Keypad keys: same meaning on every layout.
        switch keyCode {
        case 69: return .zoomIn
        case 78: return shift ? nil : .zoomOut
        case 82: return shift ? nil : .actualSize
        default: break
        }
        var key = characters ?? ""
        if usesNonLatinLetters(key) {
            key = [24: "=", 27: "-", 29: "0"][keyCode] ?? ""
        }
        switch key {
        case "=", "+": return .zoomIn
        // ⇧ allowed: on AZERTY the digits need it (⌘⇧à is ⌘0).
        case "-": return .zoomOut
        case "0": return .actualSize
        default: return nil
        }
    }

    /// A letter from a non-Latin script (Cyrillic, Greek, Hebrew, Arabic, CJK…):
    /// that layout has no = − 0 of its own on those keys, so the key position
    /// counts. Latin layouts keep their own characters there (German ß and
    /// Spanish ¡ are not zoom keys), and dead keys (empty) are left alone.
    static func usesNonLatinLetters(_ s: String) -> Bool {
        guard let u = s.unicodeScalars.first else { return false }
        // Arabic ٠, Persian ۰, Devanagari ० on the 0 key: the key position counts.
        if !u.isASCII, u.properties.numericType == .decimal { return true }
        guard u.properties.isAlphabetic else { return false }
        let v = u.value
        if v < 0x0370 { return false }                   // ASCII, Latin-1, Latin Extended A/B, IPA
        if (0x1E00...0x1EFF).contains(v) { return false } // Latin Extended Additional
        return true
    }
}
