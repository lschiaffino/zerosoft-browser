import Foundation

/// JavaScript dialogs (alert / confirm / prompt) and file choosers, decided
/// per tab. A page can't use them to lock the browser or pose as it:
/// - only the tab in front may show one (a background tab can't pop a dialog
///   over the page you are looking at); others get the "dismissed" answer;
/// - from the second dialog on, the user can tick "Don't allow more
///   dialogs from this page". That silences the tab until the user types an
///   address (and the site for the life of the tab), so neither a reload loop
///   nor hopping to random subdomains brings them back;
/// - a hard cap stops an endless alert loop even if the user never ticks
///   the box. Counts and the silence reset only on navigations the user
///   types, never on ones the page starts.
public struct PageDialogGate: Sendable {
    public enum Decision: Equatable, Sendable {
        /// Show it; `offerBlock`: add the "Don't allow more dialogs" checkbox.
        case show(offerBlock: Bool)
        /// Answer for the user without showing anything: alert returns,
        /// confirm returns false, prompt returns null, a file chooser returns
        /// no files.
        case suppress
    }

    /// Dialogs shown between two typed navigations before the rest are suppressed.
    public static let maxPerPage = 20

    /// Dialogs shown since the user last typed an address in this tab.
    public private(set) var shownThisPage = 0
    /// Sites the user silenced in this tab (memory only).
    public private(set) var blockedSites: Set<String> = []
    /// The user silenced this tab; lifted by a typed navigation.
    public private(set) var silenced = false

    public init() {}

    /// `site`: the top page's host ("" for pages without one).
    /// `busy`: the window already shows a sheet or a dialog.
    public func decide(site: String, isFrontTab: Bool, busy: Bool) -> Decision {
        guard isFrontTab, !busy, !silenced, !blockedSites.contains(site.lowercased()), shownThisPage < Self.maxPerPage else { return .suppress }
        return .show(offerBlock: shownThisPage >= 1)
    }

    public mutating func didShow() { shownThisPage += 1 }

    /// The user ticked "Don't allow more dialogs from this page".
    public mutating func block(site: String) {
        blockedSites.insert(site.lowercased())
        silenced = true
    }

    /// The user typed an address (or picked one from the bar) in this tab.
    /// Navigations the page starts (reloads, redirects, script clicks) keep
    /// the count and the silence.
    public mutating func userNavigated() {
        shownThisPage = 0
        silenced = false
    }
}

/// Pace for dialogs the browser answers without showing them (background
/// tab, silenced page, cap reached). An instant answer lets
/// `while (true) confirm()` make thousands of round trips per second through
/// the browser's main thread; instead, after `freeBurst` in a row each answer
/// waits twice as long as the previous one (25 ms, 50 ms … up to `maxDelay`).
/// A pause of `resetAfter` between two requests starts over.
public struct DialogThrottle: Sendable {
    public static let freeBurst = 3
    public static let firstDelay: TimeInterval = 0.025
    public static let maxDelay: TimeInterval = 1
    public static let resetAfter: TimeInterval = 2

    private var streak = 0
    private var last: TimeInterval?

    public init() {}

    /// Seconds to wait before answering the suppressed dialog requested at `now`.
    public mutating func delay(now: TimeInterval) -> TimeInterval {
        if let last, now >= last, now - last < Self.resetAfter { streak += 1 } else { streak = 1 }
        last = now
        guard streak > Self.freeBurst else { return 0 }
        let exponent = Double(min(streak - Self.freeBurst - 1, 30))
        return min(Self.maxDelay, Self.firstDelay * pow(2, exponent))
    }

    /// The page is in a dialog loop: past the free burst, and its last
    /// request is recent enough to continue the streak.
    public func isPacing(now: TimeInterval) -> Bool {
        guard let last, streak > Self.freeBurst else { return false }
        return now >= last && now - last < Self.resetAfter
    }

    /// The user acted (typed an address): a fresh start.
    public mutating func reset() {
        streak = 0
        last = nil
    }
}

/// Ending the process of a page closed while looping on dialogs (its script
/// would keep running in a process WebKit may reuse). Never when the process
/// is shared with another live tab (a window.open popup shares its opener's)
/// or unknown: that would crash a page the user still has open.
public enum HungPagePolicy {
    public static func shouldEndProcess(looping: Bool, pid: Int32?, otherTabPIDs: Set<Int32>, hasRelatedTabs: Bool) -> Bool {
        guard looping, !hasRelatedTabs, let pid, pid > 0 else { return false }
        return !otherTabPIDs.contains(pid)
    }
}

/// What a dialog shows. The title is written by the browser from the frame's
/// security origin, never by the page; the page's message is shown as plain,
/// capped text under it.
public enum PageDialogText {
    public static let maxMessage = 1500
    public static let maxLines = 25
    public static let maxDefaultValue = 1000

    /// `frameHost`: host of the frame that called the dialog (nil or "" for
    /// opaque origins: sandboxed frames, data:, about:blank).
    /// `topHost`: host of the tab's page. `isMainFrame`: the call came from the top page.
    public static func title(frameHost: String?, frameScheme: String?, topHost: String?, isMainFrame: Bool) -> String {
        var host = (frameHost ?? "").lowercased()
        let top = (topHost ?? "").lowercased()
        // A top page with an opaque origin (CSP sandbox) is still that URL's page.
        if host.isEmpty, isMainFrame { host = top }
        if host.isEmpty {
            if frameScheme?.lowercased() == "file" { return isMainFrame ? "This file says" : "An embedded file says" }
            return isMainFrame ? "This page says" : "An embedded page says"
        }
        if isMainFrame || host == top { return "\(host) says" }
        return "An embedded page on \(host) says"
    }

    /// The page's message, made safe to show: no bidi overrides or invisible
    /// format characters (they can reorder or hide text, e.g. a fake phone
    /// number or URL), no control characters, at most `maxLines` lines with
    /// no long runs of blank lines (pushing text out of sight), and at most
    /// `maxMessage` characters.
    /// Unicode scalars read from the page's text at most (a huge message is
    /// never scanned or laid out whole), and combining marks kept per letter.
    public static let maxScalars = 6000
    public static let maxMarksPerLetter = 4

    public static func message(_ raw: String) -> String {
        var scalars = String.UnicodeScalarView()
        var marks = 0
        var cut = false
        for (i, s) in raw.unicodeScalars.enumerated() {
            if i >= maxScalars { cut = true; break }
            if s == "\r" { continue }
            if s == "\t" { scalars.append(" "); marks = 0; continue }
            guard s == "\n" || !isInvisible(s) else { continue }
            // "Zalgo" stacks: one character with thousands of marks.
            if isMark(s) { marks += 1; if marks > maxMarksPerLetter { continue } } else if !isJoiner(s) { marks = 0 }
            scalars.append(s)
        }
        var lines: [Substring] = []
        var blankRun = 0
        for line in String(scalars).split(separator: "\n", omittingEmptySubsequences: false) {
            let blank = line.allSatisfy { $0.isWhitespace || $0 == "\u{2800}" }
            blankRun = blank ? blankRun + 1 : 0
            if blankRun > 1 { continue } // at most one empty line in a row
            lines.append(blank ? "" : line)
        }
        while lines.first == "" { lines.removeFirst() }
        while lines.last == "" { lines.removeLast() }
        var truncated = cut
        if lines.count > maxLines { lines = Array(lines.prefix(maxLines)); truncated = true }
        var out = lines.joined(separator: "\n")
        if out.count > maxMessage { out = String(out.prefix(maxMessage)); truncated = true }
        return truncated ? out + "…" : out
    }

    /// A prompt's prefilled value: one line, no invisible characters, capped.
    public static func defaultValue(_ raw: String?) -> String {
        var out = String.UnicodeScalarView()
        var marks = 0
        for s in (raw ?? "").unicodeScalars.prefix(maxDefaultValue * 2) {
            if s == "\n" || s == "\r" || s == "\t" { out.append(" "); marks = 0; continue }
            if isInvisible(s) { continue }
            if isMark(s) { marks += 1; if marks > maxMarksPerLetter { continue } } else if !isJoiner(s) { marks = 0 }
            out.append(s)
        }
        return String(String(out).prefix(maxDefaultValue))
    }

    /// ZWJ / ZWNJ join, they don't start a new letter: marks keep counting.
    static func isJoiner(_ s: Unicode.Scalar) -> Bool { s.value == 0x200D || s.value == 0x200C }

    static func isMark(_ s: Unicode.Scalar) -> Bool {
        switch s.properties.generalCategory {
        case .nonspacingMark, .spacingMark, .enclosingMark: return true
        default: return false
        }
    }

    /// Control characters, bidi controls and other zero-width format
    /// characters (category Cf), plus Hangul fillers that render as blanks.
    /// The zero-width joiner and non-joiner stay: emoji sequences (👩‍💻),
    /// Persian and Indic text need them.
    static func isInvisible(_ s: Unicode.Scalar) -> Bool {
        if s.value == 0x200D || s.value == 0x200C { return false }
        switch s.properties.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator: return true
        default: break
        }
        return [0x115F, 0x1160, 0x3164, 0xFFA0, 0x180E].contains(s.value)
    }
}

/// Counts the regular files a folder upload would send (symlinks are not
/// followed, hidden files count: WebKit sends them too), up to `cap`.
public enum FolderCount {
    /// Also stops (and reports `cap`) after visiting `cap * 10` entries, so
    /// a tree of empty folders can't keep it busy.
    public static func regularFiles(in urls: [URL], cap: Int) -> Int {
        var n = 0, visited = 0
        for url in urls {
            guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey]) else { continue }
            for case let file as URL in e {
                visited += 1
                if (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true { n += 1 }
                if n >= cap || visited >= cap * 10 { return cap }
            }
        }
        return n
    }
}

/// The line in a file chooser that says who is asking.
public enum FileChooserText {
    /// Folder uploads stop counting here and say "10,000 or more".
    public static let folderCountCap = 10_000

    /// `site`: who receives the files; for an iframe, "ads.test, embedded in mail.test".
    public static func receiver(frameHost: String?, topHost: String?, isMainFrame: Bool) -> String {
        let host = (frameHost ?? "").lowercased()
        let top = (topHost ?? "").lowercased()
        if isMainFrame || host == top { return host.isEmpty ? top : host }
        let embedder = top.isEmpty ? "this page" : top
        return host.isEmpty ? "an embedded page in \(embedder)" : "\(host), embedded in \(embedder)"
    }

    public static func folderQuestion(count: Int, folders: [String], site: String) -> (title: String, detail: String) {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Locale(identifier: "en_US")
        let number = f.string(from: NSNumber(value: count)) ?? "\(count)"
        let files = count >= folderCountCap ? "\(number) or more files" : count == 1 ? "1 file" : "\(number) files"
        let what = folders.count == 1
            ? "\u{201C}\(PageDialogText.defaultValue(folders[0]))\u{201D} and its subfolders"
            : "\(folders.count) folders and their subfolders"
        return ("Upload \(files) to \(site.isEmpty ? "this page" : site)?",
                "This sends every file in \(what). Only do this if you trust the site.")
    }

    public static func message(frameHost: String?, topHost: String?, isMainFrame: Bool, multiple: Bool, directories: Bool) -> String {
        let what = directories ? "a folder" : (multiple ? "files" : "a file")
        let host = (frameHost ?? "").lowercased()
        let top = (topHost ?? "").lowercased()
        if host.isEmpty { return "Choose \(what) to share with \(isMainFrame ? "this page" : "an embedded page")" }
        if isMainFrame || host == top { return "Choose \(what) to share with \(host)" }
        return "Choose \(what) to share with \(host), embedded in \(top.isEmpty ? "this page" : top)"
    }
}
