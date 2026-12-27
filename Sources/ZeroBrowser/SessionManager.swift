import AppKit
import BrowserCore

/// Keeps windows and tabs across quits, crashes and reboots.
///
/// Only web URLs and titles are written, to a 0600 file in
/// ~/Library/Application Support/ZeroBrowser (never the network). Restored
/// tabs come back asleep except the selected one per window, so a big session
/// costs ~1 MB per tab and sends no requests until a tab is clicked.
/// `defaults write ZeroBrowser restoreSession -bool false` turns it off and
/// deletes the file.
final class SessionManager {
    static let shared = SessionManager()

    /// Off in test modes (--selftest, --bench, --keytest) unless a file is given.
    private(set) var enabled = false
    private var file = SessionFile(url: SessionFile.defaultURL)
    var windows: () -> [BrowserWindowController] = { [] }
    private var pending: DispatchWorkItem?
    private var lastWritten: SessionSnapshot?

    static var userWantsRestore: Bool {
        UserDefaults.standard.object(forKey: "restoreSession") as? Bool ?? true
    }

    /// `customFile`: `--session-file path` (tests and manual checks).
    func configure(testMode: Bool, customFile: URL?) {
        if let customFile { file = SessionFile(url: customFile) }
        guard Self.userWantsRestore else {
            enabled = false
            if customFile == nil { file.delete() } // turning it off forgets the last session
            return
        }
        enabled = !testMode || customFile != nil
    }

    /// The session to restore at launch, or nil.
    func loadForRestore() -> SessionSnapshot? {
        // lastWritten stays nil: the first save rewrites the file in its
        // sanitized form (drops entries an edited file may have added).
        guard enabled, let s = file.load(), !s.isEmpty else { return nil }
        return s
    }

    /// Called on any tab change; coalesces into at most one write per second.
    func scheduleSave() {
        guard enabled, pending == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.pending = nil
            self?.saveNow()
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }

    func currentSnapshot() -> SessionSnapshot {
        let ws = windows().filter { !$0.tabs.isEmpty }.map { $0.sessionWindow() }.filter { !$0.tabs.isEmpty }
        return SessionSnapshot(windows: Array(ws.prefix(SessionSnapshot.maxWindows)))
    }

    /// Writes the current session. With no window open (the last window was
    /// just closed, the app is quitting) the previous file is kept, like
    /// Chrome bringing back the last window you closed. Open windows with
    /// only start pages mean "nothing to restore": the file is removed.
    func saveNow() {
        pending?.cancel(); pending = nil
        guard enabled else { return }
        guard windows().contains(where: { !$0.tabs.isEmpty }) else { return }
        let s = currentSnapshot()
        guard s != lastWritten else { return }
        if s.isEmpty {
            file.delete()
            lastWritten = s
            return
        }
        do {
            try file.save(s)
            lastWritten = s
        } catch {
            NSLog("zerosoft: session save failed: \(error.localizedDescription)")
        }
    }
}
