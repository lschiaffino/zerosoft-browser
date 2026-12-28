/// A page's `<title>` made safe to show in browser chrome: the tab strip, the
/// window title (and with it the Window menu, Mission Control and the Dock),
/// history and bookmarks.
///
/// The title is page-controlled. Without cleaning, a bidi override reorders
/// what follows it ("Invoice\u{202E}fdp.app" reads "Invoice ppa.pdf"), zero-width
/// and other invisible characters hide text or make a blank tab, line breaks
/// push the real title out of a one-line label, and a "Zalgo" stack of
/// combining marks draws over the neighbouring tabs.
public enum PageTitle {
    /// Characters kept at most (history and bookmarks use the same cap).
    public static let maxLength = 300
    /// Combining marks kept per letter (like page dialogs).
    public static let maxMarksPerLetter = PageDialogText.maxMarksPerLetter
    /// Unicode scalars read from the raw title at most.
    public static let maxScanned = 20_000

    /// The cleaned title, or nil when nothing visible is left (callers then
    /// fall back to the host, like an untitled page).
    ///   - Bidi controls (embeddings, overrides, isolates, LRM/RLM/ALM),
    ///     controls, tabs, line and paragraph separators become a space, so
    ///     the text they hid stays visibly apart.
    ///   - Other invisible format characters (zero-width space, soft hyphen,
    ///     word joiner, stray tag characters, BOM) and blank "filler" letters
    ///     are dropped. ZWJ/ZWNJ, variation selectors and the tag sequences of
    ///     subdivision flags (🏴󠁧󠁢󠁳󠁣󠁴󠁿) stay: emoji, Persian and Indic text need
    ///     them. So do visible Arabic signs that Unicode files as format (۝).
    ///   - Combining marks are capped per letter; runs of spaces collapse to
    ///     one; the ends are trimmed; at most `maxLength` characters.
    ///   - Joiners, marks and variation selectors alone are not a title.
    public static func clean(_ raw: String?, maxLength: Int = maxLength) -> String? {
        guard let raw, maxLength > 0 else { return nil }
        var out = String.UnicodeScalarView()
        var marks = 0
        var pendingSpace = false
        var kept = 0 // scalars in `out` (counting the view is O(n))
        var scanned = 0
        var visible = false // a scalar that draws something on its own
        var inFlagTags = false // after U+1F3F4, until the cancel tag U+E007F
        // A huge title is never scanned whole: enough kept scalars for
        // `maxLength` letters with their marks and joiners, and a hard cap on
        // what is read (so a run of blanks can't hide the real title, but
        // megabytes of them aren't scanned on every tab-strip redraw).
        for s in raw.unicodeScalars {
            scanned += 1
            if scanned > maxScanned || kept >= maxLength * 8 { break }
            let isTag = (0xE0020...0xE007F).contains(s.value)
            if isTag && inFlagTags {
                out.append(s); kept += 1
                if s.value == 0xE007F { inFlagTags = false }
                continue
            }
            inFlagTags = false
            if isSeparator(s) { pendingSpace = true; marks = 0; continue }
            if isDropped(s) { continue }
            if PageDialogText.isMark(s) {
                marks += 1
                if marks > maxMarksPerLetter { continue }
            } else if !PageDialogText.isJoiner(s) {
                marks = 0
            }
            if pendingSpace {
                if kept > 0 { out.append(" "); kept += 1 }
                pendingSpace = false
            }
            out.append(s)
            kept += 1
            if s.value == 0x1F3F4 { inFlagTags = true }
            if !visible, !PageDialogText.isMark(s), !PageDialogText.isJoiner(s), !isVariationSelector(s) { visible = true }
        }
        guard visible else { return nil }
        let t = String(out)
        let capped = t.count > maxLength ? String(t.prefix(maxLength)) : t
        let trimmed = capped.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Shown as a single space.
    static func isSeparator(_ s: Unicode.Scalar) -> Bool {
        switch s.value {
        case 0x202A...0x202E, 0x2066...0x2069, 0x200E, 0x200F, 0x061C: return true // bidi controls
        case 0x2800: return true // braille blank: renders as an empty cell
        default: break
        }
        if s.properties.isWhitespace { return true } // spaces, NBSP, ideographic space…
        switch s.properties.generalCategory {
        case .control, .lineSeparator, .paragraphSeparator: return true
        default: return false
        }
    }

    /// Removed without a trace.
    static func isDropped(_ s: Unicode.Scalar) -> Bool {
        if PageDialogText.isJoiner(s) { return false }
        switch s.value {
        // Visible format characters (Arabic number and end-of-ayah signs,
        // Syriac abbreviation mark, Kaithi number signs): they draw a glyph.
        case 0x0600...0x0605, 0x06DD, 0x070F, 0x0890, 0x0891, 0x08E2, 0x110BD, 0x110CD: return false
        case 0x115F, 0x1160, 0x3164, 0xFFA0, 0x180E: return true // Hangul/Mongolian fillers
        case 0x034F, 0x17B4, 0x17B5: return true // invisible marks
        default: break
        }
        return s.properties.generalCategory == .format
    }

    static func isVariationSelector(_ s: Unicode.Scalar) -> Bool {
        (0xFE00...0xFE0F).contains(s.value) || (0xE0100...0xE01EF).contains(s.value)
    }
}
