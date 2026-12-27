import Foundation

/// What is written to disk so windows and tabs come back after a quit,
/// crash or reboot. Deliberately small: only web URLs and titles. Back/forward
/// state is not persisted (WebKit's session blob can carry form data).
public struct SessionSnapshot: Codable, Equatable, Sendable {
    public static let currentVersion = 1
    /// Caps so a runaway session can't make the file (or the next launch) huge.
    public static let maxWindows = 50
    public static let maxTabsPerWindow = 500
    public static let maxTitleLength = 300
    public static let maxURLLength = 8 * 1024

    public struct TabEntry: Codable, Equatable, Sendable {
        public var url: String
        public var title: String?
        public init(url: String, title: String?) { self.url = url; self.title = title }
    }

    public struct Window: Codable, Equatable, Sendable {
        public var tabs: [TabEntry]
        public var selected: Int
        public init(tabs: [TabEntry], selected: Int) { self.tabs = tabs; self.selected = selected }
    }

    public var version: Int
    public var windows: [Window]

    public init(windows: [Window]) {
        version = Self.currentVersion
        self.windows = windows
    }

    public var isEmpty: Bool { windows.allSatisfy { $0.tabs.isEmpty } }

    /// A URL safe to write to disk and reload later: http(s) only, with any
    /// `user:password@` removed. Start pages, about:, file:, data:, blob: and
    /// javascript: URLs are dropped (nil).
    public static func persistableURL(_ url: URL?) -> String? {
        guard let url, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              var c = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = c.host, !host.isEmpty else { return nil }
        c.user = nil
        c.password = nil
        guard let s = c.url?.absoluteString, s.utf8.count <= maxURLLength else { return nil }
        return s
    }

    /// Builds a window entry from live tabs, dropping tabs that can't be
    /// persisted and keeping `selected` pointing at the same tab (or the
    /// nearest kept one before it).
    public static func window(tabs: [(url: URL?, title: String?)], selected: Int) -> Window {
        var entries: [TabEntry] = []
        var newSelected = 0
        for (i, t) in tabs.enumerated() {
            guard entries.count < maxTabsPerWindow, let u = persistableURL(t.url) else { continue }
            let title = t.title.map { String($0.prefix(maxTitleLength)) }
            entries.append(TabEntry(url: u, title: (title?.isEmpty ?? true) ? nil : title))
            if i <= selected { newSelected = entries.count - 1 }
        }
        return Window(tabs: entries, selected: newSelected)
    }

    public func encoded() throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return try e.encode(self)
    }

    /// Parses a session file. Returns nil for corrupt files or a version we
    /// don't know (never crashes, never half-restores). Re-validates every
    /// URL: the file lives on disk and could have been edited.
    public static func decode(_ data: Data) -> SessionSnapshot? {
        guard let s = try? JSONDecoder().decode(SessionSnapshot.self, from: data), s.version == currentVersion else { return nil }
        let windows: [Window] = s.windows.prefix(maxWindows).compactMap { w in
            let tabs = w.tabs.prefix(maxTabsPerWindow).compactMap { t -> TabEntry? in
                guard let u = persistableURL(URL(string: t.url)) else { return nil }
                return TabEntry(url: u, title: t.title.map { String($0.prefix(maxTitleLength)) })
            }
            guard !tabs.isEmpty else { return nil }
            return Window(tabs: Array(tabs), selected: min(max(0, w.selected), tabs.count - 1))
        }
        return SessionSnapshot(windows: windows)
    }
}

/// Reads and writes the session file: atomic replace, owner-only permissions.
public struct SessionFile: Sendable {
    public let url: URL

    public init(url: URL) { self.url = url }

    /// ~/Library/Application Support/ZeroBrowser/session.json
    public static var defaultURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("ZeroBrowser", isDirectory: true).appendingPathComponent("session.json")
    }

    public func load() -> SessionSnapshot? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return SessionSnapshot.decode(data)
    }

    /// Writes atomically (temp file + rename), so a crash mid-write keeps the
    /// previous session. The file is readable by the owner only.
    public func save(_ snapshot: SessionSnapshot) throws {
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let data = try snapshot.encoded()
        let tmp = dir.appendingPathComponent(".session-\(UUID().uuidString).tmp")
        guard fm.createFile(atPath: tmp.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        do {
            _ = try fm.replaceItemAt(url, withItemAt: tmp)
        } catch {
            try? fm.removeItem(at: tmp)
            throw error
        }
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    public func delete() { try? FileManager.default.removeItem(at: url) }
}
