import Foundation

/// One interactive or structural element of a page, as the agent may see it.
/// Everything here comes from the page and is untrusted data.
public struct PageElement: Codable, Sendable, Equatable {
    public var id: Int
    public var role: String
    public var name: String
    public var href: String?
    public var inputType: String?

    public init(id: Int, role: String, name: String, href: String? = nil, inputType: String? = nil) {
        self.id = id; self.role = role; self.name = name; self.href = href; self.inputType = inputType
    }
}

/// A sanitized, size-capped view of a tab. Built by `snapshot.js` in an
/// isolated content world; hidden and near-invisible text is dropped there.
public struct PageSnapshot: Codable, Sendable, Equatable {
    public var url: String
    public var title: String
    public var headings: [String]
    public var elements: [PageElement]
    public var text: String
    /// Count of text nodes the walker skipped because a human could not see them.
    public var hiddenTextDropped: Int

    public init(url: String, title: String, headings: [String], elements: [PageElement], text: String, hiddenTextDropped: Int) {
        self.url = url; self.title = title; self.headings = headings
        self.elements = elements; self.text = text; self.hiddenTextDropped = hiddenTextDropped
    }

    public var host: String { URL(string: url)?.host?.lowercased() ?? "" }

    /// Returns a copy with every string capped and stripped of control and
    /// bidi-override characters, so page text cannot smuggle formatting.
    public func sanitized(textLimit: Int = 8_000, labelLimit: Int = 120, maxElements: Int = 300) -> PageSnapshot {
        PageSnapshot(
            url: Sanitizer.clean(url, limit: 2_048),
            title: Sanitizer.clean(title, limit: 200),
            headings: headings.prefix(50).map { Sanitizer.clean($0, limit: labelLimit) },
            elements: elements.prefix(maxElements).map {
                PageElement(id: $0.id, role: Sanitizer.clean($0.role, limit: 24),
                            name: Sanitizer.clean($0.name, limit: labelLimit),
                            href: $0.href.map { Sanitizer.clean($0, limit: 2_048) },
                            inputType: $0.inputType.map { Sanitizer.clean($0, limit: 24) })
            },
            text: Sanitizer.clean(text, limit: textLimit),
            hiddenTextDropped: hiddenTextDropped
        )
    }
}

public enum Sanitizer {
    /// Removes C0/C1 controls (except newline/tab), zero-width and bidi
    /// override characters, collapses whitespace runs and caps length.
    public static func clean(_ s: String, limit: Int) -> String {
        var out = String.UnicodeScalarView()
        var lastWasSpace = false
        for scalar in s.unicodeScalars {
            if isBanned(scalar) { continue }
            let isSpace = scalar == " " || scalar == "\t" || scalar == "\u{00A0}"
            if isSpace {
                if lastWasSpace { continue }
                out.append(" "); lastWasSpace = true
            } else {
                out.append(scalar); lastWasSpace = false
            }
            if out.count >= limit { break }
        }
        return String(out).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func isBanned(_ c: Unicode.Scalar) -> Bool {
        switch c.value {
        case 0x0A: return false
        case 0x00...0x1F, 0x7F...0x9F: return true
        case 0x200B...0x200F, 0x202A...0x202E, 0x2060...0x2064, 0x2066...0x2069, 0xFEFF: return true
        case 0xE0000...0xE007F: return true // tag characters (ASCII smuggling)
        default: return false
        }
    }
}
