import Foundation

/// File ▸ Save As… (⌘S), as in Safari: the page as a Web Archive, or its
/// source as the server sent it. Pure logic, unit-tested; the save sheet and
/// the write are in the app (PageSaving.swift).
public enum PageSave {
    public enum Format: Int, CaseIterable, Sendable {
        case webArchive = 0
        case pageSource = 1

        /// The Format popup's item.
        public var title: String {
            switch self {
            case .webArchive: return "Web Archive"
            case .pageSource: return "Page Source"
            }
        }
    }

    /// Only web pages are saved: not the start page, a file or a data: URL.
    public static func canSave(_ url: URL?) -> Bool {
        guard let scheme = url?.scheme?.lowercased() else { return false }
        return scheme == "http" || scheme == "https"
    }

    /// The page's main resource, read from a web archive (a property list
    /// WebKit writes: `WebMainResource` with the page's markup, its MIME
    /// type, text encoding and address). Nil for anything else. The markup
    /// is the page serialized as it is now (a text page comes back wrapped
    /// in HTML), so it's used for the MIME type, never as Page Source.
    public struct MainResource: Equatable, Sendable {
        public let data: Data
        public let mimeType: String?
        public let textEncoding: String?
        public let url: String?
    }

    /// Archives bigger than this aren't parsed for their source (the
    /// archive itself can still be saved).
    public static let maxArchiveBytes = 512 * 1024 * 1024

    public static func mainResource(ofArchive archive: Data) -> MainResource? {
        guard archive.count <= maxArchiveBytes,
              let plist = try? PropertyListSerialization.propertyList(from: archive, options: [], format: nil),
              let root = plist as? [String: Any],
              let main = root["WebMainResource"] as? [String: Any],
              let data = main["WebResourceData"] as? Data else { return nil }
        return MainResource(data: data,
                            mimeType: main["WebResourceMIMEType"] as? String,
                            textEncoding: main["WebResourceTextEncodingName"] as? String,
                            url: main["WebResourceURL"] as? String)
    }

    /// The extension Page Source is saved with, or nil when the page isn't
    /// text (an image or a PDF shown in the tab: only Web Archive then).
    public static func sourceExtension(mimeType: String?) -> String? {
        guard let raw = mimeType?.lowercased() else { return nil }
        let mime = raw.split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? raw
        switch mime {
        case "text/html": return "html"
        case "application/xhtml+xml": return "xhtml"
        case "text/plain": return "txt"
        default: return nil
        }
    }

    /// The extension a format is saved with.
    public static func fileExtension(_ format: Format, mimeType: String?) -> String? {
        switch format {
        case .webArchive: return "webarchive"
        case .pageSource: return sourceExtension(mimeType: mimeType)
        }
    }

    /// The name shown in the save sheet, for the chosen format. The title is
    /// page-controlled and gets the download sanitizer (see PageExport).
    public static func suggestedName(title: String?, url: URL?, format: Format, mimeType: String?) -> String {
        PageExport.fileName(title: title, url: url, ext: fileExtension(format, mimeType: mimeType) ?? "webarchive")
    }

    /// The name in the save sheet after the Format popup changes: the old
    /// format's extension is swapped for the new one's, whatever the user
    /// typed before it. A name without it gets the new one appended.
    public static func renamed(_ name: String, from old: String, to new: String) -> String {
        let oldSuffix = "." + old
        let base = name.lowercased().hasSuffix(oldSuffix.lowercased()) ? String(name.dropLast(oldSuffix.count)) : name
        return PageExport.withExtension(base.isEmpty ? "Untitled" : base, new)
    }
}
