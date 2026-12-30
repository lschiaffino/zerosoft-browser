import AppKit
import BrowserCore
import WebKit

/// Native bar over the top of a tab whose page stopped responding (a script
/// stuck in a loop). The page can't draw over it, cover it or click it.
final class UnresponsiveBar: NSView {
    let titleLabel = NSTextField(labelWithString: "")
    let detailLabel = NSTextField(wrappingLabelWithString: "")
    let waitButton = NSButton(title: "Wait", target: nil, action: nil)
    let stopButton = NSButton(title: "Stop Page", target: nil, action: nil)

    override init(frame: NSRect) {
        super.init(frame: frame)
        let icon = NSImageView(image: NSImage(systemSymbolName: "hourglass", accessibilityDescription: nil)!)
        icon.symbolConfiguration = .init(pointSize: 18, weight: .regular)
        icon.contentTintColor = .secondaryLabelColor
        icon.setContentHuggingPriority(.required, for: .horizontal)
        icon.setAccessibilityElement(false)
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingMiddle
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        detailLabel.font = .systemFont(ofSize: 12)
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let texts = NSStackView(views: [titleLabel, detailLabel])
        texts.orientation = .vertical
        texts.alignment = .leading
        texts.spacing = 2
        for b in [waitButton, stopButton] {
            b.bezelStyle = .rounded
            b.controlSize = .regular
            b.setContentHuggingPriority(.required, for: .horizontal)
            b.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        // No key equivalents: Return or Escape typed in the address bar must
        // never stop a page.
        stopButton.hasDestructiveAction = true
        let row = NSStackView(views: [icon, texts, waitButton, stopButton])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 10
        row.setCustomSpacing(16, after: texts)
        row.edgeInsets = NSEdgeInsets(top: 10, left: 14, bottom: 10, right: 14)
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        let line = NSBox()
        line.boxType = .separator
        line.translatesAutoresizingMaskIntoConstraints = false
        addSubview(line)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor),
            row.bottomAnchor.constraint(equalTo: line.topAnchor),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            line.leadingAnchor.constraint(equalTo: leadingAnchor),
            line.trailingAnchor.constraint(equalTo: trailingAnchor),
            line.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        setAccessibilityRole(.group)
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(host: String, otherTabHosts: [String]) {
        titleLabel.stringValue = UnresponsiveText.title(host: host)
        detailLabel.stringValue = UnresponsiveText.detail(otherTabHosts: otherTabHosts)
        setAccessibilityLabel(titleLabel.stringValue)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
    }

    // Clicks never fall through to the page under it.
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) ?? (frame.contains(point) ? self : nil) }
}

extension BrowserWindowController {
    static var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime }

    /// WebKit SPI (WKNavigationDelegatePrivate): an input event or other
    /// message went unanswered for ~3 s. Without the SPI nothing calls it and
    /// the browser behaves as before (closing the tab still works).
    @objc(_webViewWebProcessDidBecomeUnresponsive:)
    func webViewWebProcessDidBecomeUnresponsive(_ webView: WKWebView) {
        guard let tab = tabs.first(where: { $0.liveWebView === webView }) else { return }
        tab.unresponsive.becameUnresponsive(now: Self.uptime)
        if tab === current { syncUnresponsiveBar() }
    }

    @objc(_webViewWebProcessDidBecomeResponsive:)
    func webViewWebProcessDidBecomeResponsive(_ webView: WKWebView) {
        guard let tab = tabs.first(where: { $0.liveWebView === webView }) else { return }
        tab.unresponsive.becameResponsive()
        if tab === current { syncUnresponsiveBar() }
    }

    /// Shows the bar for the current tab if its page is hung (and the user
    /// isn't waiting), over the web view and its find highlights.
    func syncUnresponsiveBar() {
        // Same moments (tab switch, commit, crash, stop): the lookalike
        // warning follows, and gives way while this bar is up.
        defer { syncLookalikeBar() }
        let wasShown = unresponsiveBar.superview != nil
        unresponsiveBar.removeFromSuperview()
        let now = Self.uptime
        guard let tab = current, tab.crashNotice == nil, tab.liveWebView != nil else { return }
        guard tab.unresponsive.showsBar(now: now) else {
            if let at = tab.unresponsive.nextCheck(now: now) {
                DispatchQueue.main.asyncAfter(deadline: .now() + (at - now) + 0.05) { [weak self, weak tab] in
                    guard let self, let tab, tab === self.current else { return }
                    self.syncUnresponsiveBar()
                }
            }
            return
        }
        unresponsiveBar.show(host: Self.host(of: tab), otherTabHosts: sharingTabs(of: tab).map(Self.host(of:)))
        unresponsiveBar.waitButton.target = self
        unresponsiveBar.waitButton.action = #selector(waitForUnresponsivePage(_:))
        unresponsiveBar.stopButton.target = self
        unresponsiveBar.stopButton.action = #selector(stopUnresponsivePage(_:))
        unresponsiveBar.translatesAutoresizingMaskIntoConstraints = false
        webContainer.addSubview(unresponsiveBar, positioned: .above, relativeTo: nil)
        NSLayoutConstraint.activate([
            unresponsiveBar.topAnchor.constraint(equalTo: webContainer.topAnchor),
            unresponsiveBar.leadingAnchor.constraint(equalTo: webContainer.leadingAnchor),
            unresponsiveBar.trailingAnchor.constraint(equalTo: webContainer.trailingAnchor),
        ])
        if !wasShown {
            NSAccessibility.post(element: unresponsiveBar, notification: .announcementRequested,
                                 userInfo: [.announcement: unresponsiveBar.titleLabel.stringValue,
                                            .priority: NSAccessibilityPriorityLevel.high.rawValue])
        }
    }

    /// Not visible to the page: no globals, no DOM, no events.
    static let probeWorld = WKContentWorld.world(name: "zerosoft-probe")

    /// Asks the tab's page process for an empty answer. None within
    /// UnresponsiveState.probeTimeout: the bar, as if WebKit had reported
    /// it; the answer, whenever it comes, takes it away.
    /// Only for a committed page in a window that is shown and not
    /// minimized (WebKit throttles pages in hidden windows, which could look
    /// like a hang).
    func probeResponsiveness(_ tab: Tab) {
        guard let wv = tab.liveWebView, tab.committedURL != nil, tab.crashNotice == nil, !tab.stoppedByUser,
              !tab.unresponsive.isUnresponsive, let window, window.isVisible, !window.isMiniaturized
        else { return }
        tab.probeID += 1
        let id = tab.probeID, generation = tab.pageGeneration
        var answered = false
        wv.evaluateJavaScript("0", in: nil, in: Self.probeWorld) { [weak self, weak tab] _ in
            // Any completion counts, errors included (the page went away or
            // its process ended: either way nothing is hung any more). Only
            // for the same page: a late answer from the previous page's
            // process says nothing about the new one.
            answered = true
            guard let self, let tab, tab.liveWebView === wv, tab.pageGeneration == generation,
                  tab.unresponsive.fromProbe else { return }
            tab.unresponsive.probeAnswered()
            let c = self.owner(of: tab)
            if tab === c.current { c.syncUnresponsiveBar() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + UnresponsiveState.probeTimeout) { [weak self, weak tab] in
            // One more turn: if this app's own main thread was stalled, the
            // answer may be queued right behind this timer.
            DispatchQueue.main.async { [weak self, weak tab] in
                guard let self, let tab, !answered, tab.probeID == id, tab.liveWebView === wv,
                      tab.pageGeneration == generation, tab.crashNotice == nil, !tab.stoppedByUser else { return }
                let c = self.owner(of: tab)
                // A page waiting for you to answer its alert/confirm (shown,
                // or held back by dialog pacing) isn't hung: WebKit pauses its
                // own check then too.
                // Same for a page waiting inside window.print() for the sheet.
                guard c.pageDialog?.tab !== tab, tab.pendingSuppressedCount == 0, !c.isWaitingInPrint(tab) else { return }
                tab.unresponsive.probeTimedOut(now: Self.uptime)
                if tab === c.current { c.syncUnresponsiveBar() }
            }
        }
    }

    static func host(of tab: Tab) -> String { tab.committedURL?.host ?? tab.url?.host ?? "" }

    /// Every tab of every window (processes are shared across windows).
    var allTabs: [Tab] {
        let all = (NSApp.delegate as? AppDelegate)?.windows.flatMap(\.tabs) ?? []
        return all.contains { $0 === tabs.first } ? all : all + tabs
    }

    /// Other live tabs (any window) whose page runs in `tab`'s process.
    func sharingTabs(of tab: Tab) -> [Tab] {
        guard let pid = Tab.processID(of: tab.liveWebView) else { return [] }
        return allTabs.filter { $0 !== tab && Tab.processID(of: $0.liveWebView) == pid }
    }

    /// The window controller showing `tab`.
    func owner(of tab: Tab) -> BrowserWindowController {
        (NSApp.delegate as? AppDelegate)?.windows.first { $0.tabs.contains { $0 === tab } } ?? self
    }

    @objc func waitForUnresponsivePage(_ sender: Any?) {
        guard let tab = current else { return }
        tab.unresponsive.wait(now: Self.uptime)
        syncUnresponsiveBar()
    }

    /// ⌘R on a hung page. A reload alone never finishes there (WebKit waits
    /// on the hung process), so it stops the page and loads it again in a
    /// new process — unless that would stop other tabs too: then the bar
    /// comes back to say which, and the user decides.
    func reloadUnresponsivePage(_ tab: Tab) {
        tab.reloadAfterStop = true
        stopUnresponsivePage(nil, askIfShared: true)
    }

    /// Only the bar's Stop Page button stops other tabs: it has named them.
    @objc func stopUnresponsivePage(_ sender: Any?) { stopUnresponsivePage(sender, askIfShared: false) }

    /// Ends the hung page's WebContent process. Every tab in that process
    /// (the bar named them) shows "You stopped this page" with Reload;
    /// none reloads by itself, so a page that hangs on load can't come back
    /// and hang again.
    /// `askIfShared`: ⌘R and the toolbar X. If other tabs would stop too,
    /// the bar comes back to name them instead, and the user decides.
    func stopUnresponsivePage(_ sender: Any?, askIfShared: Bool) {
        guard let tab = current, tab.unresponsive.isUnresponsive, let wv = tab.liveWebView else { current?.reloadAfterStop = false; return }
        if askIfShared, !sharingTabs(of: tab).isEmpty {
            tab.reloadAfterStop = false
            tab.unresponsive.showAgain()
            syncUnresponsiveBar()
            NSSound.beep()
            return
        }
        let pid = Tab.processID(of: wv)
        let killSPI = NSSelectorFromString("_killWebContentProcessAndResetState")
        guard pid != nil || wv.responds(to: killSPI) else { NSSound.beep(); tab.reloadAfterStop = false; return }
        let stopped = [tab] + sharingTabs(of: tab)
        // Cleared only when a new page commits (Tab.pageCommitted): however
        // late WebKit reports the end, it's never taken for a crash and
        // never reloads the page by itself.
        // Set before the kill: the end can be reported at once.
        let saved = stopped.map(\.unresponsive)
        for t in stopped {
            t.stoppedByUser = true
            t.stopShown = false
            t.stopEndPending = true
            t.unresponsive.becameResponsive()
        }
        // Every page in the process reports its end
        // (webViewWebContentProcessDidTerminate → showStopped).
        // kill() can fail (e.g. EPERM under App Sandbox): then WebKit's SPI.
        let killed = pid.map { Darwin.kill($0, SIGKILL) == 0 } ?? false
        if !killed {
            guard wv.responds(to: killSPI) else {
                // Nothing was stopped: the bar stays, nothing claims otherwise.
                for (t, u) in zip(stopped, saved) { t.stoppedByUser = false; t.stopEndPending = false; t.unresponsive = u }
                tab.reloadAfterStop = false
                NSSound.beep()
                syncUnresponsiveBar()
                return
            }
            wv.perform(killSPI) // may or may not report the end
        }
        for t in stopped {
            t.flushSuppressedDialogs()
            let controller = owner(of: t)
            if t === controller.current { controller.syncUnresponsiveBar() }
        }
        // Backstop: a page whose end isn't reported (yet) shows the panel anyway.
        DispatchQueue.main.asyncAfter(deadline: .now() + (killed ? 2 : 0)) { [weak self] in
            guard let self else { return }
            for t in stopped where t.stoppedByUser && !t.stopShown {
                let controller = self.owner(of: t)
                guard controller.tabs.contains(where: { $0 === t }) else { continue }
                controller.showStopped(t)
            }
        }
    }

    /// The panel for a page the user stopped. Never counted as a crash.
    /// After ⌘R on a hung page, the page loads again at once instead.
    /// Runs once per stop (the end report and the backstop both call it).
    func showStopped(_ tab: Tab) {
        guard tab.stoppedByUser, !tab.stopShown else { return }
        tab.stopShown = true
        dismissPageDialog(for: tab)
        tab.rememberCrashedPage()
        tab.unresponsive.becameResponsive()
        tab.crashNotice = .stopped
        tab.reloadOnSelect = false
        let reload = tab.reloadAfterStop && tab === current
        tab.reloadAfterStop = false
        if reload { reloadCrashedPage(nil) }
        if tab === current {
            syncUnresponsiveBar()
            syncCrashPanel()
        }
        syncChrome()
    }
}
