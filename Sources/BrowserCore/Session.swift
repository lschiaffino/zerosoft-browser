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
    /// Larger files are ignored before parsing (a sane session is a few KB).
    public static let maxFileBytes = 5 * 1024 * 1024

    /// Query/fragment parameters that carry one-time or secret values (OAuth
    /// codes and tokens, magic links, password resets). Removed before a URL
    /// is written, so they never sit in a file or Time Machine backup and are
    /// not replayed when the tab reloads.
    public static let sensitiveParameters: Set<String> = [
        "access_token", "id_token", "refresh_token", "token", "code", "auth", "authtoken", "auth_token",
        "password", "passwd", "pwd", "pass", "secret", "client_secret", "otp", "session", "sessionid", "sid",
        "key", "apikey", "api_key", "signature", "sig", "jwt", "ticket", "nonce", "magic", "reset_token",
    ]

    public struct TabEntry: Codable, Equatable, Sendable {
        public var url: String
        public var title: String?
        /// Pinned tab; left out of the file when not pinned.
        public var pinned: Bool?
        public init(url: String, title: String?, pinned: Bool? = nil) {
            self.url = url; self.title = title; self.pinned = pinned == true ? true : nil
        }

        private enum CodingKeys: String, CodingKey { case url, title, pinned }

        /// A `pinned` that isn't a Bool (an edited file) counts as not
        /// pinned instead of failing the whole session.
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            url = try c.decode(String.self, forKey: .url)
            title = try c.decodeIfPresent(String.self, forKey: .title)
            pinned = (try? c.decodeIfPresent(Bool.self, forKey: .pinned)) == true ? true : nil
        }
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
    /// `user:password@` and secret-looking parameters removed (a fragment
    /// holding one is dropped whole). Start pages, about:, file:, data:,
    /// blob: and javascript: URLs are dropped (nil).
    public static func persistableURL(_ url: URL?) -> String? {
        guard let url, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              var c = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = c.host, !host.isEmpty else { return nil }
        c.user = nil
        c.password = nil
        if let items = c.queryItems {
            let kept = items.filter { !isSensitive($0.name) }
            if kept.count != items.count { c.queryItems = kept.isEmpty ? nil : kept }
        }
        if let f = c.fragment, fragmentLooksSensitive(f) { c.fragment = nil }
        guard let s = c.url?.absoluteString, s.utf8.count <= maxURLLength else { return nil }
        return s
    }

    static func isSensitive(_ name: String) -> Bool { sensitiveParameters.contains(name.lowercased()) }

    /// `#access_token=…&state=…` or `#/cb?code=…`: parses key=value pairs.
    static func fragmentLooksSensitive(_ fragment: String) -> Bool {
        let tail = fragment.split(separator: "?", maxSplits: 1).last.map(String.init) ?? fragment
        return tail.split(separator: "&").contains { pair in
            guard let eq = pair.firstIndex(of: "=") else { return false }
            let raw = String(pair[..<eq])
            return isSensitive(raw.removingPercentEncoding ?? raw)
        }
    }

    /// Builds a window entry from live tabs, dropping tabs that can't be
    /// persisted and keeping `selected` pointing at the same tab (or the
    /// nearest kept one before it). Callers pass a nil URL for tabs that
    /// must not be kept (start page, the result of a form POST).
    public static func window(tabs: [(url: URL?, title: String?)], selected: Int) -> Window {
        window(tabs: tabs.map { ($0.url, $0.title, false) }, selected: selected)
    }

    public static func window(tabs: [(url: URL?, title: String?, pinned: Bool)], selected: Int) -> Window {
        var entries: [TabEntry] = []
        var newSelected = 0
        for (i, t) in tabs.enumerated() {
            guard entries.count < maxTabsPerWindow, let u = persistableURL(t.url) else { continue }
            entries.append(TabEntry(url: u, title: cleanTitle(t.title), pinned: t.pinned))
            if i <= selected { newSelected = entries.count - 1 }
        }
        return Window(tabs: entries, selected: newSelected)
    }

    /// The page picks its title: it is cleaned like the tab strip's (no bidi
    /// overrides, invisible characters, line breaks or mark stacks) before it
    /// is written, and again when a file is read (it could have been edited,
    /// or written by an older version). Nothing visible left: no title, and
    /// the restored tab shows the host, as a live one does.
    static func cleanTitle(_ raw: String?) -> String? {
        PageTitle.clean(raw, maxLength: maxTitleLength)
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
            // Index in the file, so `selected` follows its tab when pinned
            // tabs are moved to the front (an edited file may mix them).
            let kept = w.tabs.prefix(maxTabsPerWindow).enumerated().compactMap { (i, t) -> (Int, TabEntry)? in
                guard let u = persistableURL(URL(string: t.url)) else { return nil }
                return (i, TabEntry(url: u, title: cleanTitle(t.title), pinned: t.pinned))
            }
            guard !kept.isEmpty else { return nil }
            let ordered = kept.filter { $0.1.pinned == true } + kept.filter { $0.1.pinned != true }
            let wanted = min(max(0, w.selected), w.tabs.count - 1)
            // The selected tab, or the nearest kept one before it (as `window(tabs:)`).
            let sel = kept.last { $0.0 <= wanted }?.0 ?? kept[0].0
            let selected = ordered.firstIndex { $0.0 == sel } ?? 0
            return Window(tabs: ordered.map(\.1), selected: selected)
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

    public enum LoadResult: Equatable, Sendable {
        case missing
        case loaded(SessionSnapshot)
        /// Exists but unreadable, too big, corrupt or from a newer version.
        case unusable
    }

    public func read() -> LoadResult {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return .missing }
        if let size = (try? fm.attributesOfItem(atPath: url.path))?[.size] as? Int, size > SessionSnapshot.maxFileBytes {
            return .unusable
        }
        guard let data = try? Data(contentsOf: url), let s = SessionSnapshot.decode(data) else { return .unusable }
        return .loaded(s)
    }

    public func load() -> SessionSnapshot? {
        if case .loaded(let s) = read() { return s }
        return nil
    }

    /// Moves an unusable file to `session.bad.json` (replacing an older one)
    /// so it is kept for inspection and never overwritten by a fresh session.
    public func setAside() {
        let bad = url.deletingLastPathComponent().appendingPathComponent("session.bad.json")
        try? FileManager.default.removeItem(at: bad)
        try? FileManager.default.moveItem(at: url, to: bad)
    }

    /// Writes atomically (temp file + rename), so a crash mid-write keeps the
    /// previous session. The file is readable by the owner only.
    public func save(_ snapshot: SessionSnapshot) throws {
        try PrivateFile.write(try snapshot.encoded(), to: url)
    }

    public func delete() { try? FileManager.default.removeItem(at: url) }

    /// Deletes the copy `setAside()` kept (it lists tabs too).
    public func deleteSetAside() {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent().appendingPathComponent("session.bad.json"))
    }
}

/// Owner-only files in our Application Support folder (session, history).
public enum PrivateFile {
    /// Writes atomically (temp file + rename), so a crash mid-write keeps the
    /// previous file. Folder 0700; the file is created 0600 (never
    /// world-readable) and flushed to disk before the rename, so a power cut
    /// can't leave an empty file.
    public static func write(_ data: Data, to url: URL) throws {
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        let tmp = dir.appendingPathComponent(".\(url.deletingPathExtension().lastPathComponent)-\(UUID().uuidString).tmp")
        let fd = open(tmp.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard fd >= 0 else { throw CocoaError(.fileWriteUnknown) }
        let ok = data.withUnsafeBytes { buf -> Bool in
            guard let base = buf.baseAddress else { return true }
            var off = 0
            while off < buf.count {
                let n = Darwin.write(fd, base + off, buf.count - off)
                if n <= 0 { return false }
                off += n
            }
            return fsync(fd) == 0
        }
        close(fd)
        guard ok else { try? fm.removeItem(at: tmp); throw CocoaError(.fileWriteUnknown) }
        do {
            _ = try fm.replaceItemAt(url, withItemAt: tmp)
        } catch {
            try? fm.removeItem(at: tmp)
            throw error
        }
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// Contents if the file exists and is at most `maxBytes`.
    public static func read(_ url: URL, maxBytes: Int) -> Data? {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int,
              size <= maxBytes else { return nil }
        return try? Data(contentsOf: url)
    }
}
