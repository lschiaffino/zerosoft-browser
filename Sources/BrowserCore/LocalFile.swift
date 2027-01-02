import Foundation

/// File ▸ Open File… (⌘O), as in Safari: a page saved with Save As… (a web
/// archive or its source), a PDF, a text file or an image, opened from disk.
/// Pure logic, unit-tested; the panel and the load are in the app
/// (OpenFile.swift).
///
/// - WebKit is given read access to the one file picked (the smallest grant
///   it takes). Measured (--openfile-test): the page's scripts can't read
///   the text of the file next to it, by XMLHttpRequest or through a frame
///   (each file is its own origin; `allowFileAccessFromFileURLs` stays
///   off), nor files elsewhere such as /etc/hosts. WebKit still shows
///   pictures and styles from the file's own folder, as a saved page
///   needs, without the script reading them.
/// - A web archive is someone else's page, frozen: it opens with JavaScript
///   off, so a downloaded .webarchive can't run its scripts on this Mac
///   (measured: with scripts on, the test archive's script rewrites it).
///   HTML files keep scripts (a page you wrote or saved yourself), under
///   the file-origin rules above.
/// - Nothing about local files is kept: no history, no session entry; the
///   agent never reads or acts on file: pages (AgentCore's policy).
public enum LocalFile {
    /// What Open File… offers and opens, by extension (lowercased).
    public static let openableExtensions: [String] = [
        "html", "htm", "xhtml", "webarchive", "pdf", "txt", "svg",
        "png", "jpg", "jpeg", "gif", "webp", "heic",
    ]

    /// Whether `url` is a local file Open File… may load: a file: URL to a
    /// file (not a folder) of one of the openable kinds.
    public static func canOpen(_ url: URL?) -> Bool {
        guard let url, url.isFileURL, !url.hasDirectoryPath, !url.path.isEmpty,
              url.host == nil || url.host == "" || url.host == "localhost" else { return false }
        return openableExtensions.contains(url.pathExtension.lowercased())
    }

    /// A local web archive: opened with JavaScript off.
    public static func isWebArchive(_ url: URL?) -> Bool {
        guard let url, url.isFileURL else { return false }
        return url.pathExtension.lowercased() == "webarchive"
    }

    /// Whether a main-frame load of `url` may run the page's JavaScript.
    public static func allowsScripts(_ url: URL?) -> Bool { !isWebArchive(url) }

    /// The read access WebKit is given: the file itself (WebKit adds its
    /// folder's pictures and styles for display, see above).
    public static func readAccess(for url: URL) -> URL { url.standardizedFileURL }
}
