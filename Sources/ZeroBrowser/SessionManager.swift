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

    static var userWantsRestore: Bool { BrowserSettings.isOn(.restoreSession, in: AppSettings.defaults) }

    private var testMode = false
    private var usesRealFile = true

    /// `customFile`: `--session-file path` (tests and manual checks). Test
    /// modes without one never read, write or delete the real session.
    func configure(testMode: Bool, customFile: URL?) {
        if let customFile { file = SessionFile(url: customFile) }
        let realFile = customFile == nil
        self.testMode = testMode
        usesRealFile = realFile
        if testMode && realFile { enabled = false; return }
        guard Self.userWantsRestore else {
            enabled = false
            if realFile { file.delete(); file.deleteSetAside() } // turning it off forgets the last session
            return
        }
        enabled = true
    }

    /// Settings ▸ "Reopen windows and tabs": applies now. Off forgets the
    /// last session (deletes the file); on saves the current one. A test
    /// without its own file never touches the real one.
    func userChangedRestore() {
        if testMode && usesRealFile { enabled = false; return }
        if Self.userWantsRestore {
            guard !enabled else { return }
            enabled = true
            lastWritten = nil
            scheduleSave()
        } else {
            pending?.cancel(); pending = nil
            enabled = false
            lastWritten = nil
            file.delete()
            file.deleteSetAside()
        }
    }

    /// The session to restore at launch, or nil.
    func loadForRestore() -> SessionSnapshot? {
        guard enabled else { return nil }
        switch file.read() {
        case .missing:
            return nil
        case .unusable:
            // Corrupt, oversized or from a newer build: keep it aside rather
            // than letting the next save replace or delete it.
            NSLog("zerosoft: session file unusable, moved to session.bad.json")
            file.setAside()
            return nil
        case .loaded(let s):
            // lastWritten stays nil: the first save rewrites the file in its
            // sanitized form (drops entries an edited file may have added).
            return s.isEmpty ? nil : s
        }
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

    /// Windows that belong in the session file: never private ones.
    func savedWindows() -> [BrowserWindowController] { windows().filter { $0.mode.savedInSession } }

    func currentSnapshot() -> SessionSnapshot {
        SessionSnapshot.from(windows().filter { !$0.tabs.isEmpty }.map { (mode: $0.mode, window: $0.sessionWindow()) })
    }

    /// Writes the current session. With no window open (the last window was
    /// just closed, the app is quitting) the previous file is kept, like
    /// Chrome bringing back the last window you closed. Open windows with
    /// only start pages mean "nothing to restore": the file is removed.
    func saveNow() {
        pending?.cancel(); pending = nil
        guard enabled else { return }
        // Only private windows open: the last normal session stays as it was.
        guard savedWindows().contains(where: { !$0.tabs.isEmpty }) else { return }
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
