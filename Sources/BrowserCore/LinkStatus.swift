import Foundation

/// What the status bubble says about the link under the pointer, as the
/// bubble in the bottom corner of Chrome, Firefox and Edge (Safari has it
/// only with View ▸ Show Status Bar, hidden by default). It's the "hover
/// before you click" check, so it is built to be read at a glance:
/// - the host comes first and is never truncated: only the path, query and
///   fragment after it are cut (a middle-truncated address can hide where it
///   really goes);
/// - the host is the one the link really opens: no `user:password@` in
///   front (`https://paypal.com@evil.example/` shows `evil.example`), in
///   Unicode only when the address bar would show it that way, with a
///   warning when it imitates a well-known site;
/// - the path stays percent-encoded, so right-to-left marks and lookalike
///   characters can't make it read differently;
/// - links that don't open a page say what they do, without echoing a
///   script or an embedded file.
/// The link comes from the page, so everything here is untrusted text to
/// show, never acted on.
public enum LinkStatus {
    public struct Line: Equatable, Sendable {
        /// What a click with the held keys does ("Open in a new tab: "), if
        /// not the usual.
        public var action: String?
        /// Plain text before the host: a description ("Email to ") or the
        /// `http://` of an insecure address. Never truncated.
        public var lead: String
        /// Drawn in bold and never truncated. Empty when there is no host.
        public var host: String
        /// The rest of the address; the only part the bubble may truncate.
        public var rest: String
        /// A warning line (a lookalike host).
        public var warning: String?

        public init(action: String? = nil, lead: String = "", host: String = "", rest: String = "", warning: String? = nil) {
            self.action = action
            self.lead = lead
            self.host = host
            self.rest = rest
            self.warning = warning
        }

        /// The whole line as one string (VoiceOver, tests).
        public var text: String {
            (action ?? "") + lead + host + rest + (warning.map { " — \($0)" } ?? "")
        }
    }

    /// Longest `rest` kept; the bubble truncates further to fit.
    public static let maxRest = 300
    /// Longest host shown (DNS allows 253; anything longer isn't a real one).
    public static let maxHost = 253

    /// Held keys as NSEvent reports them, decoupled from AppKit.
    public struct Keys: Equatable, Sendable {
        public var command = false, shift = false, option = false, control = false
        public init(command: Bool = false, shift: Bool = false, option: Bool = false, control: Bool = false) {
            self.command = command; self.shift = shift; self.option = option; self.control = control
        }
    }

    /// `label` is the link's text as the page shows it (see `LinkText`).
    /// `pinnedAt`: the page's address when the tab is pinned and the link
    /// is in its main frame. A plain click on a link to another site opens
    /// it in a new tab in front then (`TabPinning.linkOpensNewTab`). Two
    /// cases a hover can't see: a click over the pop-up budget (a pop-up
    /// allowed in the last second) stays in the tab, and so does a link
    /// whose `target` names a frame.
    public static func line(for url: URL, label: String? = nil, keys: Keys = Keys(), switchToNewTabs: Bool = false,
                            pinnedAt: URL? = nil) -> Line {
        let scheme = url.scheme?.lowercased() ?? ""
        switch scheme {
        case "http", "https":
            var line = web(url, secure: scheme == "https")
            line.action = action(keys: keys, switchToNewTabs: switchToNewTabs, downloads: true)
            if keys == Keys(), TabPinning.linkOpensNewTab(isPinned: pinnedAt != nil, userClick: true, method: "GET",
                                                          fromMainFrame: true, current: pinnedAt, target: url) {
                line.action = "Open in a new tab and show it: "
            }
            if let says = LinkText.mismatch(label: label, target: url) {
                line.warning = [line.warning, says].compactMap { $0 }.joined(separator: " · ")
            }
            return line
        case "javascript":
            return Line(lead: "Runs a script on this page")
        case "data":
            return Line(lead: "Opens data embedded in the page")
        case "mailto":
            return Line(lead: "Email to ", rest: cap(opaque(url), 120))
        case "tel":
            return Line(lead: "Call ", rest: cap(opaque(url), 60))
        case "blob":
            // blob:https://site.example/uuid — named by the page that made it.
            let inner = URL(string: String(url.absoluteString.dropFirst("blob:".count)))
            let secure = inner?.scheme?.lowercased() != "http"
            let host = inner?.host.map { h in shownHost(h, port: inner?.port.flatMap { isDefault($0, secure: secure) ? nil : $0 }) } ?? ""
            return Line(lead: host.isEmpty ? "Opens data made by the page" : "Opens data made by ", host: host,
                        warning: Lookalike.match(url: url).map(Self.warning))
        case "file":
            return Line(lead: "File: ", rest: cap(url.path.isEmpty ? "/" : url.path, maxRest))
        case "about":
            return Line(rest: cap(url.absoluteString, maxRest))
        default:
            // zoommtg:, slack:, … — the click leaves the browser.
            let name = scheme.isEmpty ? "" : " (\(cap(scheme, 40)):)"
            return Line(lead: "Opens another app\(name): ", rest: cap(opaque(url), maxRest))
        }
    }

    /// An http(s) address: host in front, the rest after it.
    static func web(_ url: URL, secure: Bool) -> Line {
        // URL.host keeps the ASCII (`xn--`) form; URLComponents would decode
        // it to percent-encoded UTF-8 and skip the address bar's IDN checks.
        let lead = secure ? "" : "http://"
        guard let rawHost = url.host, !rawHost.isEmpty else {
            // No host: what's after the scheme, without any user part.
            return Line(lead: lead, rest: cap(String(URLUserInfo.displayString(url).drop { $0 != "/" }.drop { $0 == "/" }), maxRest))
        }
        let host = shownHost(rawHost, port: url.port.flatMap { isDefault($0, secure: secure) ? nil : $0 })
        let warning = Lookalike.match(url: url).map(Self.warning)
        var rest = ""
        if let c = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            rest = c.percentEncodedPath
            if rest == "/" { rest = "" }
            if let q = c.percentEncodedQuery { rest += "?" + q }
            if let f = c.percentEncodedFragment { rest += "#" + f }
        } else {
            rest = afterAuthority(url.absoluteString)
        }
        return Line(lead: lead, host: host, rest: cap(rest, maxRest), warning: warning)
    }

    static func warning(_ m: Lookalike.Match) -> String { "looks like \(m.site ?? m.name)" }

    /// The path, query and fragment of `s` as written: everything from the
    /// first `/`, `?` or `#` after `scheme://authority`.
    static func afterAuthority(_ s: String) -> String {
        guard let r = s.range(of: "://") else { return "" }
        let tail = s[r.upperBound...]
        guard let i = tail.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) else { return "" }
        let rest = String(tail[i...])
        return rest == "/" ? "" : rest
    }

    static func isDefault(_ port: Int, secure: Bool) -> Bool { port == (secure ? 443 : 80) }

    /// The host as the address bar shows it, with a port when it isn't the
    /// scheme's default; capped, never truncated by the bubble.
    static func shownHost(_ raw: String, port: Int?) -> String {
        let bare = raw.hasPrefix("[") ? raw : raw.contains(":") ? "[\(raw)]" : HostDisplay.displayHost(raw.lowercased())
        let shown = bare.count > maxHost ? "…" + cap(String(bare.suffix(maxHost)), maxHost) : cap(bare, maxHost)
        return port.map { "\(shown):\($0)" } ?? shown
    }

    /// Everything after `scheme:` as the page wrote it (percent-encoded).
    static func opaque(_ url: URL) -> String {
        let s = url.absoluteString
        guard let colon = s.firstIndex(of: ":") else { return s }
        return String(s[s.index(after: colon)...])
    }

    /// At most `n` characters, with an ellipsis when cut; control and
    /// format characters (bidi overrides, zero-width) become U+FFFD.
    static func cap(_ s: String, _ n: Int) -> String {
        var out = ""
        var count = 0
        for ch in s {
            if count == n { return out + "…" }
            let bad = ch.unicodeScalars.contains { $0.properties.generalCategory == .control || $0.properties.generalCategory == .format }
            out.append(bad ? "\u{FFFD}" : ch)
            count += 1
        }
        return out
    }

    /// What a click with `keys` does, when it isn't a plain open.
    static func action(keys: Keys, switchToNewTabs: Bool, downloads: Bool) -> String? {
        if downloads, LinkClick.downloads(command: keys.command, shift: keys.shift, control: keys.control,
                                          option: keys.option, button: 0) {
            return "Download: "
        }
        switch LinkClick.disposition(command: keys.command, shift: keys.shift, control: keys.control, button: 0,
                                     switchToNewTabs: switchToNewTabs) {
        case .asUsual: return nil
        case .newTab(let foreground): return foreground ? "Open in a new tab and show it: " : "Open in a new tab: "
        }
    }
}
