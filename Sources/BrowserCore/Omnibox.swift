import Foundation

/// Address bar input: URL if it looks like one, otherwise a private search.
public enum Omnibox {
    public static func url(for input: String) -> URL? {
        let s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if let u = address(s) { return u }
        var c = URLComponents(string: "https://duckduckgo.com/")!
        c.queryItems = [URLQueryItem(name: "q", value: s)]
        return c.url
    }

    /// ⌃Return's address for a bare site name, as in Chrome and Firefox:
    /// `example` → `https://www.example.com/`, `example/docs?x=1` →
    /// `https://www.example.com/docs?x=1`. Nil (a plain Return) for
    /// anything else: text with a dot, a space, a scheme or a port, a name
    /// that is all digits, letters outside ASCII, or a punycode `xn--`
    /// name (no lookalike `.com` is ever made up from them).
    public static func dotCom(_ input: String) -> URL? {
        let s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let slash = s.firstIndex { $0 == "/" || $0 == "?" || $0 == "#" } ?? s.endIndex
        let name = s[..<slash].lowercased()
        let rest = s[slash...]
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789-")
        guard !name.isEmpty, name.count <= 63, name.allSatisfy(allowed.contains),
              !name.hasPrefix("-"), !name.hasSuffix("-"), !name.allSatisfy(\.isNumber), !name.hasPrefix("xn--"),
              !rest.contains(where: \.isWhitespace) else { return nil }
        let tail = rest.isEmpty ? "/" : (rest.hasPrefix("/") ? String(rest) : "/" + rest)
        guard let url = URL(string: "https://www.\(name).com\(tail)"), url.host == "www.\(name).com" else { return nil }
        return url
    }

    /// The web address `input` names, or nil when Return would search for it.
    public static func address(_ input: String) -> URL? {
        let s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if let u = URL(string: s), let scheme = u.scheme, ["http", "https"].contains(scheme.lowercased()), u.host != nil { return u }
        if !s.contains(" "), s.contains("."), let u = URL(string: "https://" + s), u.host != nil { return u }
        return nil
    }
}
