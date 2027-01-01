import Foundation

/// Naming for File ▸ Export as PDF…. Pure logic, unit-tested; the print
/// operation itself is in the app (PagePrinting.swift).
public enum PageExport {
    /// The suggested file name for a page saved as PDF. The title is
    /// page-controlled, so it gets the download sanitizer: no bidi overrides
    /// ("Invoice\u{202E}fdp.app" can't pose as something else), no invisible
    /// or control characters, no hidden-file dot, no path separators (a "/"
    /// in a title becomes "-" rather than cutting it), capped in length, and
    /// it always ends in ".pdf". Falls back to the host, then "Untitled".
    public static func pdfName(title: String?, url: URL?) -> String {
        fileName(title: title, url: url, ext: "pdf")
    }

    /// The same, for any extension (File ▸ Save As…: "webarchive", "html").
    /// A title already ending in `ext` doesn't get it twice.
    public static func fileName(title: String?, url: URL?, ext: String) -> String {
        for candidate in [title, url?.host] {
            guard var raw = candidate else { continue }
            // Slashes, and their lookalikes (division slash, fraction slash), become "-".
            for slash in ["/", "\\", "\u{2215}", "\u{2044}"] { raw = raw.replacingOccurrences(of: slash, with: "-") }
            // Raw text, not a URL path: "100%25 done" must stay as typed.
            guard let name = DownloadNaming.clean(raw, decodePercent: false) else { continue }
            return withExtension(name, ext)
        }
        return "Untitled." + ext
    }

    static func withPDFExtension(_ name: String) -> String { withExtension(name, "pdf") }

    static func withExtension(_ name: String, _ ext: String) -> String {
        let suffix = "." + ext
        var b = name.lowercased().hasSuffix(suffix.lowercased()) ? String(name.dropLast(suffix.count)) : name
        while b.utf8.count + suffix.utf8.count > DownloadNaming.maxNameBytes, !b.isEmpty { b.removeLast() }
        // After the cut too: it may end on a space or a dot ("name..pdf").
        var previous = ""
        while b != previous {
            previous = b
            b = b.trimmingCharacters(in: .whitespaces)
            while b.hasSuffix(".") { b.removeLast() }
        }
        return (b.isEmpty ? "Untitled" : b) + suffix
    }
}
