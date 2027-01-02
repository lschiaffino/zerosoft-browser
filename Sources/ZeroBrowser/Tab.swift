import BrowserCore
import WebKit

/// One tab = one WKWebView. WebKit runs its content in a separate
/// WebContent process; the agent reads it from an isolated content world.
///
/// A background tab can be *suspended*: its web view is torn down (so its
/// WebContent process exits) and only the URL, title and back/forward state
/// are kept in memory. Touching `webView` resumes it.
final class Tab: NSObject {
    static let agentWorld = WKContentWorld.world(name: "zerosoft-agent")

    var onChange: (() -> Void)?
    /// The page entered, left or is moving in or out of full screen.
    var onFullscreenChange: (() -> Void)?
    /// Callers of `exitFullscreen` waiting for the page to be back in its window.
    private var fullscreenWaiters: [() -> Void] = []
    /// WebKit didn't leave full screen in time (a hung page) and its window
    /// was taken off screen: nothing waits on it again until it does leave.
    private var fullscreenAbandoned = false
    /// A print() from full screen is on its way to the sheet (`pageAskedToPrint`).
    var printLeftFullscreen = false
    /// JavaScript dialogs: per-page count and sites the user silenced.
    var dialogGate = PageDialogGate()
    /// `window.print()` from this tab's pages (`PagePrintGate`).
    var printGate = PagePrintGate()
    /// Camera/microphone refusals and questions since the last typed address.
    var media = MediaTabState()
    var location = LocationTabState()
    /// Allow This Time grants: for the page on screen only, forgotten at the
    /// next main-frame commit (`pageCommitted`). WebKit keeps a grant for the
    /// page's life anyway; these stop a second request on it asking again.
    var pageMedia = MediaConsent()
    var pageLocation = LocationConsent()
    /// A camera, microphone or location request that came while this tab was
    /// in the background or under another sheet: asked when it can be seen
    /// (`MediaPermissionPolicy.waitsToAsk`), refused if the page goes. One
    /// per kind ("camera", "location"…), so a location request can't crowd
    /// out the camera; WebKit's handler is answered exactly once either way.
    private var waitingQuestions: [String: (generation: Int, retry: () -> Void, deny: () -> Void)] = [:]

    /// Keeps a request for later. False if one of that kind already waits (refuse this one).
    func waitToAsk(kind: String, retry: @escaping () -> Void, deny: @escaping () -> Void) -> Bool {
        guard waitingQuestions[kind] == nil else { return false }
        waitingQuestions[kind] = (pageGeneration, retry, deny)
        return true
    }

    /// The tab can show a question now: the waiting ones are decided again
    /// (the first may ask; the rest wait behind its sheet), or refused if
    /// their page is gone.
    func askWaitingQuestion() {
        let all = waitingQuestions.sorted { $0.key < $1.key }.map(\.value)
        waitingQuestions = [:]
        for w in all {
            if w.generation == pageGeneration, liveWebView != nil { w.retry() } else { w.deny() }
        }
    }

    /// The page is leaving (navigation, close, sleep, crash): refused.
    func refuseWaitingQuestion() {
        let all = waitingQuestions.values
        waitingQuestions = [:]
        all.forEach { $0.deny() }
    }

    var hasWaitingQuestion: Bool { !waitingQuestions.isEmpty }
    /// Pace of the answers to dialogs that aren't shown (see DialogThrottle).
    var dialogThrottle = DialogThrottle()
    /// Answers to suppressed dialogs still waiting for their delay. Sent at
    /// once when the user acts on the tab (WebKit holds a navigation while a
    /// dialog is unanswered) or the tab closes.
    private var pendingSuppressed: [Int: () -> Void] = [:]
    private var nextPendingID = 0
    /// Test aid: suppressed dialogs so far, and answers still waiting.
    private(set) var suppressedDialogCount = 0
    var pendingSuppressedCount: Int { pendingSuppressed.count }

    /// Answers a dialog that isn't shown, after the throttle's delay.
    /// `answer` runs exactly once: on time, or earlier from a flush.
    func answerSuppressedDialog(_ answer: @escaping () -> Void) {
        suppressedDialogCount += 1
        let now = ProcessInfo.processInfo.systemUptime
        let delay = dialogThrottle.delay(now: now)
        guard delay > 0 else { answer(); return }
        let id = nextPendingID
        nextPendingID += 1
        pendingSuppressed[id] = answer
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.pendingSuppressed.removeValue(forKey: id)?()
        }
    }

    /// Sends every waiting answer now (user navigation, tab shown or closed),
    /// so a page that yields between dialogs lets the navigation through.
    /// (A page that never yields, `for (;;) confirm()`, can't be navigated
    /// away from in WebKit, paced or not; closing the tab always works.)
    func flushSuppressedDialogs() {
        let waiting = pendingSuppressed
        pendingSuppressed = [:]
        for id in waiting.keys.sorted() { waiting[id]?() }
    }

    /// Closing a tab: closes its Picture in Picture window, answers what waits and, if the page is looping on
    /// dialogs (an answer is waiting, or the throttle is mid-streak: between
    /// an answer and the next request nothing waits), ends its WebContent
    /// process. Observed: a closed page's script keeps running in its
    /// process, which WebKit may then hand to the next tab opened.
    /// A page WebKit reported unresponsive (`for (;;) {}`) is ended the same way.
    /// `otherTabPIDs`: processes of every other live tab, all windows.
    func closeOutDialogs(otherTabPIDs: Set<Int32>) {
        let looping = !pendingSuppressed.isEmpty || dialogThrottle.isPacing(now: ProcessInfo.processInfo.systemUptime)
            || unresponsive.isUnresponsive
        flushSuppressedDialogs()
        cancelPendingResubmit()
        refuseWaitingQuestion()
        guard let wv = liveWebView else { return }
        // A video in Picture in Picture would keep floating (and playing)
        // after its tab is gone: WebKit doesn't close it with the web view.
        wv.closeAllMediaPresentations()
        // A related tab whose process already ended (crashed, stopped) can't share this one.
        func running(_ t: Tab?) -> Bool { t?.liveWebView != nil && t?.crashNotice == nil }
        let related = popups.allObjects.contains(where: running) || (openedByPage && running(opener))
        let pid = Self.processID(of: wv)
        guard HungPagePolicy.shouldEndProcess(looping: looping, pid: pid, otherTabPIDs: otherTabPIDs, hasRelatedTabs: related),
              let pid else { return }
        wv.navigationDelegate = nil
        wv.uiDelegate = nil
        let kill = NSSelectorFromString("_killWebContentProcessAndResetState")
        if wv.responds(to: kill) { wv.perform(kill) } else { Darwin.kill(pid, SIGKILL) }
    }

    /// The tab's WebContent process id (WebKit SPI), nil if unknown.
    static func processID(of wv: WKWebView?) -> Int32? {
        let key = NSSelectorFromString("_webProcessIdentifier")
        guard let wv, wv.responds(to: key), let n = wv.value(forKey: "_webProcessIdentifier") as? NSNumber, n.int32Value > 0 else { return nil }
        return n.int32Value
    }

    /// A Tab that goes away with answers still waiting: WebKit requires
    /// every dialog completion handler to be called.
    /// Normally already flushed (close, window close); this is a backstop,
    /// sent on the main thread whichever thread releases the tab last.
    deinit {
        // Backstop: WebKit's permission handler is never dropped unanswered.
        for w in waitingQuestions.values {
            if Thread.isMainThread { w.deny() } else { DispatchQueue.main.async(execute: w.deny) }
        }
        if let handler = pendingResubmit {
            if Thread.isMainThread { handler(.cancel) } else { DispatchQueue.main.async { handler(.cancel) } }
        }
        let waiting = pendingSuppressed.sorted { $0.key < $1.key }.map(\.value)
        guard !waiting.isEmpty else { return }
        if Thread.isMainThread { waiting.forEach { $0() } } else { DispatchQueue.main.async { waiting.forEach { $0() } } }
    }
    /// The load the user started from the address bar or History menu,
    /// compared by identity, so a page's own reload, redirect or script
    /// navigation never inherits "typed": history ranking, the
    /// download-question refill and the dialog-gate reset all depend on it.
    /// Cleared when it commits, fails, or another load starts.
    var typedLoad: WKNavigation?
    /// The next main-frame policy decision belongs to `typedLoad` (used up by
    /// that decision, even a #fragment-only one that never starts a load).
    var typedAwaitingPolicy = false
    /// Crashes of this tab's WebContent process (see CrashRecovery).
    var crashRecovery = CrashRecovery()
    /// Set when a crashed page was not reloaded: the tab shows the crash panel.
    var crashNotice: CrashRecovery.Reason?
    /// The page stopped responding (WebKit SPI report); see UnresponsiveState.
    var unresponsive = UnresponsiveState()
    /// Bumped per responsiveness probe (UnresponsivePage.swift): only the
    /// latest one may raise the bar.
    var probeID = 0
    /// The user chose Stop Page: its process ending is not a crash.
    var stoppedByUser = false
    /// The stopped panel is up for the current stop (shown once per stop).
    var stopShown = false
    /// Bumped on every main-frame commit: the agent uses a page read only
    /// if the tab still shows the page it read. (Same-document changes —
    /// #fragment, pushState — don't commit; before plans act on pages, each
    /// step must also re-check the web view's URL.)
    private(set) var pageGeneration = 0
    /// WebKit hasn't reported the stopped process's end yet: that report is
    /// never a crash, even if it comes after the panel's Reload.
    var stopEndPending = false
    /// ⌘R on a hung page: load it again once its process has ended.
    var reloadAfterStop = false
    /// A background tab whose process died: reloads when selected.
    var reloadOnSelect = false
    /// Find-in-page highlights reported by find.js: current match, other
    /// matches on screen, the page's viewport width in CSS pixels, and the
    /// search generation they belong to.
    var onFindRects: (([FindGeometry.Rect], [FindGeometry.Rect], Double, Int) -> Void)?
    /// Called for every web view this tab creates (first one and after a resume).
    private var configure: (WKWebView) -> Void
    private let dataStore: WKWebsiteDataStore
    /// In a private window. Set by the window, not guessed from the store
    /// (the v1 agent profile will be in memory too, without being private).
    let isPrivate: Bool
    /// Pop-ups this tab's pages asked for: blocked list and click budget.
    var popupGate = PopupGate()
    /// What Auto-Play stopped on the page on screen (the address bar's button).
    var autoplayNotice = AutoplayNotice()
    /// Loads the blocking rules stopped since the page in front committed
    /// (WebKit reports each one; see `BrowserWindowController`).
    var blockedOnPage = 0
    /// The page on screen loaded with blocking off (its site was excepted
    /// when it was allowed). Bound to the page: changing the exception
    /// applies from the tab's next page load.
    private(set) var blockingOff = false
    /// What allowed main-frame navigations decided, by site, until a page
    /// commits (a same-document navigation decided meanwhile can't overwrite
    /// the decision for the page that is loading).
    var pendingBlocking: [String: Bool] = [:]
    /// View ▸ Reload Without Blocking: the next load of this site in this
    /// tab goes without blocking, once (Safari's "Reload Without Content
    /// Blockers"). Only a `.reload` decision takes it, and any reload
    /// decision drops it; also dropped when a page commits.
    var skipBlockingSite: String?
    /// The page opened this tab (window.open, target=_blank): only such a
    /// tab may be closed by its page's window.close().
    var openedByPage = false
    /// The tab whose page opened this one, while it exists.
    weak var opener: Tab?
    /// window.close() was called; the tab goes in a moment.
    var closing = false
    /// The opener's site when it opened this tab (window.close() returns
    /// there only if it still shows that site).
    var openerSiteAtOpen = ""
    /// A window.open popup and its opener stay awake until then.
    var linkedUntil: Date?
    static let popupLinkLifetime: TimeInterval = 15 * 60
    /// Live tabs this tab's pages opened (an OAuth popup posts its result
    /// back to the opener, so neither side is put to sleep meanwhile).
    let popups = NSHashTable<Tab>.weakObjects()
    /// WebKit's configuration for a popup this tab returns to the page
    /// (keeps window.opener); used for the first web view only.
    private var popupConfiguration: WKWebViewConfiguration?

    /// The live web view, or nil while suspended. Use this from code that must
    /// not wake the tab up (tab strip, delegate lookups, benchmarks).
    private(set) var liveWebView: WKWebView?
    private(set) var lastActive = Date()
    private var observations: [NSKeyValueObservation] = []
    /// Watches WebKit's `_isPlayingAudio` (TabAudio.swift).
    var audioObserver: PageAudioObserver?
    /// The user muted this tab. Kept across navigations, while the tab
    /// sleeps (applied again to the next web view), in Duplicate / Reopen
    /// Closed Tab, and in tabs its pages open; only the user changes it.
    /// Not saved in the session file.
    var isMuted = false
    /// Devices the user paused in this tab (capture indicator). Read when
    /// muting, before WebKit's own report of the pause may have arrived.
    /// Cleared by a new page or web view; ignored for a device WebKit
    /// reports not in use.
    var capturePausedByUser: Set<MediaDevice> = []
    /// Pinned: in the compact block at the left of the strip, kept by Close
    /// Other Tabs and Close Tabs to the Right, saved in the session. Set
    /// through `BrowserWindowController.setPinned`, which moves the tab.
    var isPinned = false
    /// Its tab group in this window (`BrowserWindowController.tabGroups`);
    /// nil for none. Kept to the groups' rules on every render.
    var groupID: UUID?
    /// Links we re-asked as this page's own noopener window.open (pinned
    /// tab, ⌘-click, the link menu), oldest first; the pop-up gate already
    /// allowed them, and createWebViewWith takes the matching one.
    /// `foreground`: select the new tab (⌘-click: no; ⌘⇧-click, pinned: yes).
    /// `newWindow`: the tab then moves to a new window (Open Link in New Window).
    var pendingLinkOpens: [(url: URL, foreground: Bool, newWindow: Bool)] = []
    /// The last tab this one opened from a link: the next goes after it.
    weak var lastLinkTab: Tab?

    // Kept while suspended.
    private var savedState: Any?
    private var savedURL: URL?
    private var savedTitle: String?

    /// Moved to another window (Move Tab to New Window): its web view's
    /// delegates, now and after any resume, are the new window's.
    func retarget(_ configure: @escaping (WKWebView) -> Void) {
        self.configure = configure
        if let wv = liveWebView { configure(wv) }
    }

    /// `restoring`: start asleep as a copy of a closed or saved tab (no web
    /// view, no WebContent process, no network) until it is selected.
    /// `popup`: the configuration WebKit passed to `createWebViewWith`.
    init(dataStore: WKWebsiteDataStore, isPrivate: Bool = false, restoring: Closed? = nil, popup: WKWebViewConfiguration? = nil,
         configure: @escaping (WKWebView) -> Void) {
        self.dataStore = dataStore
        self.isPrivate = isPrivate
        self.configure = configure
        self.popupConfiguration = popup
        super.init()
        if let restoring {
            savedURL = restoring.url
            savedTitle = restoring.title
            savedState = restoring.state
            isMuted = restoring.muted
            isPinned = restoring.pinned
        } else {
            liveWebView = makeWebView()
        }
    }

    private func makeWebView() -> WKWebView {
        // A popup must use WebKit's configuration (it ties the new page to
        // its opener) but never the opener's content controller, which holds
        // handlers bound to the opener tab: it gets its own, with the rules.
        let config = popupConfiguration ?? WKWebViewConfiguration()
        let isPopup = popupConfiguration != nil
        popupConfiguration = nil
        if isPopup {
            config.userContentController = WKUserContentController()
            ContentBlocker.shared.attach(to: config.userContentController) {}
        }
        blockingOff = false // a new web view starts with nothing loaded
        pendingBlocking = [:]
        skipBlockingSite = nil
        config.websiteDataStore = dataStore
        config.preferences.javaScriptCanOpenWindowsAutomatically = PopupBlocker.letsWebKitAsk
        config.preferences.isFraudulentWebsiteWarningEnabled = true
        // The Fullscreen API (a video player's full screen button). WebKit
        // still requires a click; the browser adds the exit notice.
        config.preferences.isElementFullscreenEnabled = true
        // Picture in Picture (a player's button, View ▸ Picture in Picture).
        Tab.allowPictureInPicture(in: config.preferences)
        // Media with sound waits for a click (public API, in case the
        // per-page Auto-Play SPI is missing); each main-frame navigation
        // then sets the site's own choice.
        config.mediaTypesRequiringUserActionForPlayback = .audio
        config.defaultWebpagePreferences.preferredContentMode = .desktop
        config.upgradeKnownHostsToHTTPS = true
        // Find-in-page rectangles: a handler that exists in the find world only.
        config.userContentController.add(FindMessageHandler(tab: self), contentWorld: Tab.findWorld, name: "zsFind")
        let wv = BrowserWebView(frame: .zero, configuration: config)
        wv.allowsBackForwardNavigationGestures = true
        wv.allowsMagnification = true
        applyInspectable(to: wv)
        observations = [
            wv.observe(\.title) { [weak self] wv, _ in
                let t = wv.title
                DispatchQueue.main.async {
                    if let t, !t.isEmpty { self?.lastTitle = t }
                    self?.onChange?()
                }
            },
            wv.observe(\.url) { [weak self] _, _ in DispatchQueue.main.async { self?.onChange?() } },
            wv.observe(\.isLoading) { [weak self] _, _ in DispatchQueue.main.async { self?.onChange?() } },
            wv.observe(\.hasOnlySecureContent) { [weak self] _, _ in DispatchQueue.main.async { self?.onChange?() } },
            wv.observe(\.cameraCaptureState) { [weak self] _, _ in DispatchQueue.main.async { self?.onChange?() } },
            wv.observe(\.microphoneCaptureState) { [weak self] _, _ in DispatchQueue.main.async { self?.onChange?() } },
            wv.observe(\.fullscreenState) { [weak self] _, _ in DispatchQueue.main.async { self?.fullscreenStateChanged() } },
        ]
        audioObserver = PageAudioObserver(wv) { [weak self] in
            self?.onChange?()
            // Every window's address-bar speaker counts other tabs' sound.
            NotificationCenter.default.post(name: .tabAudioChanged, object: self)
        }
        capturePausedByUser = [] // a new web view captures nothing yet
        if isMuted { PageAudio.setMuted(true, in: wv, pausedByUser: capturePausedByUser) }
        configure(wv)
        return wv
    }

    /// Settings ▸ Advanced ▸ Allow Web Inspector, for this tab's page.
    func applyInspectable(to wv: WKWebView? = nil) {
        guard let wv = wv ?? liveWebView else { return }
        let on = BrowserSettings.pageIsInspectable(allowed: BrowserSettings.allowsWebInspector(in: AppSettings.defaults), isPrivate: isPrivate)
        if wv.isInspectable != on { wv.isInspectable = on }
    }

    /// The page is full screen, or entering or leaving it (its web view is
    /// in WebKit's full-screen window, not in the browser window).
    var isFullscreen: Bool { (liveWebView?.fullscreenState ?? .notInFullscreen) != .notInFullscreen }

    /// Leaves page full screen, then runs `then` once the web view is back in
    /// the browser window (right away if it isn't full screen). After 2 s it
    /// runs anyway, so nothing waits forever on WebKit.
    /// `offScreenOnly`: run as soon as WebKit's full-screen window is off
    /// screen. For a page blocked in alert()/confirm()/prompt(): WebKit puts
    /// the web view back only once the page runs again, after the dialog.
    func exitFullscreen(offScreenOnly: Bool = false, then: @escaping () -> Void) {
        guard let wv = liveWebView, isFullscreen, !fullscreenAbandoned else { return then() }
        var done = false
        let once = { if !done { done = true; then() } }
        fullscreenWaiters.append(once)
        let fsWindow = wv.window
        wv.closeAllMediaPresentations {}
        if offScreenOnly { Self.poll(every: 0.05, until: { [weak wv] in wv?.window !== fsWindow || fsWindow?.isVisible != true }, then: once) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self, weak wv] in
            // A hung page never answers WebKit's exit: its full-screen window
            // must not stay on screen, unnamed, after its tab moved on.
            if !done, let fsWindow, fsWindow.isVisible, wv?.window === fsWindow {
                fsWindow.childWindows?.forEach { $0.orderOut(nil) }
                fsWindow.orderOut(nil)
            }
            if !done, self?.isFullscreen == true { self?.fullscreenAbandoned = true }
            once()
        }
    }

    /// A page question (`PageFullscreen.Question`) from this tab: leaves
    /// full screen first, waiting as that question needs, then runs `ask`.
    /// Right away when the page isn't full screen.
    func leaveFullscreen(before question: PageFullscreen.Question, _ ask: @escaping () -> Void) {
        guard isFullscreen else { return ask() }
        exitFullscreen(offScreenOnly: PageFullscreen.wait(for: question) == .offScreen, then: ask)
    }

    private static func poll(every s: Double, tries: Int = 40, until cond: @escaping () -> Bool, then: @escaping () -> Void) {
        if cond() { return then() }
        guard tries > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + s) { poll(every: s, tries: tries - 1, until: cond, then: then) }
    }

    private func fullscreenStateChanged() {
        if !isFullscreen {
            fullscreenAbandoned = false
            let waiters = fullscreenWaiters
            fullscreenWaiters = []
            waiters.forEach { $0() }
        }
        onFullscreenChange?()
    }

    /// The web view, resuming the tab first if it is suspended.
    var webView: WKWebView {
        if let liveWebView { return liveWebView }
        return resume()
    }

    var isSuspended: Bool { liveWebView == nil }
    var url: URL? { liveWebView?.url ?? savedURL }
    /// The page's own title (nil if none), for the session file.
    var title: String? {
        if let t = liveWebView?.title, !t.isEmpty { return t }
        return savedTitle
    }
    /// The page's last non-empty title (a crashed page reports none).
    private var lastTitle: String?
    /// Address of the main-frame load in progress (a crash before its commit
    /// must not lose the link the user opened).
    var pendingURL: URL?

    /// Brings a crashed page back: reload, or load the remembered address
    /// when nothing had committed yet (a reload would load nothing).
    func recoverAfterCrash() {
        flushSuppressedDialogs() // answers to the dead page
        dialogThrottle.reset() // the reloaded page starts unpaced
        // A local file loads afresh, with read access to it alone.
        if committedURL == nil || committedURL?.isFileURL == true { load(committedURL ?? url) } else { webView.reload() }
    }

    /// A new page committed: the fallbacks from a crash or a resume no longer
    /// describe it (an untitled page must not show the old page's title).
    func pageCommitted() {
        capturePausedByUser = [] // a new page starts with nothing paused
        pageMedia = MediaConsent()
        pageLocation = LocationConsent()
        savedURL = nil
        savedTitle = nil
        lastTitle = nil
        pendingURL = nil
        crashNotice = nil
        reloadOnSelect = false
        popupGate.pageChanged()
        autoplayNotice = AutoplayNotice()
        blockedOnPage = 0
        strippedOnPage = pendingStripped.flatMap { $0.url == committedURL ? $0.removed : nil } ?? []
        openedByClick = false
        pendingStripped = nil
        userResend = nil
        pageGeneration += 1
        // The new page's process answers (it may be a new process, from which
        // WebKit never reports "responsive again" for the old hang).
        unresponsive.becameResponsive()
        stoppedByUser = false
        stopShown = false
        stopEndPending = false
        reloadAfterStop = false
    }

    /// The process died: WebKit forgets the URL and title of the dead page,
    /// so keep them for the tab strip and the address bar until it reloads.
    func rememberCrashedPage() {
        savedURL = committedURL ?? pendingURL ?? savedURL
        savedTitle = lastTitle ?? savedTitle
    }

    /// What the tab strip and the window title show. The page picks its title,
    /// so it is cleaned (no bidi overrides, invisible characters or line
    /// breaks); a title with nothing visible left shows the host instead.
    var displayTitle: String {
        if let t = PageTitle.clean(title) { return t }
        if let h = url?.host { return h }
        return "New Tab"
    }

    func markActive() { lastActive = Date() }

    /// Set by the navigation delegate. A page that is the result of a form
    /// POST is never put to sleep: restoring it could re-send the form.
    var lastNavigationWasPost = false
    /// Set when a main-frame navigation is allowed, applied at its commit:
    /// whether it counts as a history visit (started by the user, not a
    /// script/meta-refresh/reload loop a page can run on its own) and
    /// whether it was a POST.
    /// `byUser`: stricter than countable, the user's own gesture (WebKit's
    /// user-gesture flag, not a script's `a.click()`), an address typed, our
    /// Back/Forward. Only such a commit refills the tab's permission
    /// question budget on a new site (`MediaTabState.committed`).
    var pendingVisit: (countable: Bool, post: Bool, byUser: Bool)?
    /// `pendingVisit` and the typed mark, bound to the WKNavigation that
    /// carries them when it starts (redirects keep the same navigation; a
    /// cancelled older load can't wipe a newer one's state).
    var visitNavigation: (navigation: WKNavigation, countable: Bool, post: Bool, typed: Bool, byUser: Bool)?
    /// The next main-frame navigation is the user's (`pendingVisit.byUser`)
    /// though WebKit doesn't flag it: our https retry of a user's
    /// navigation. Used up by that decision.
    var nextNavigationByUser = false
    /// The page on screen is the result of a POST (set at commit, unlike
    /// `lastNavigationWasPost`, which flips when the next navigation starts).
    var committedWasPost = false
    /// Whether a form re-send may ask (`FormResubmissionGate`).
    var resubmitGate = FormResubmissionGate()
    /// Set by our own Reload/Back/Forward commands, used up by the next
    /// main-frame policy decision: a re-send it triggers is the user's
    /// (`UserNavigationMark`: Back/Forward only for the entry they go to).
    var userResend: UserNavigationMark?

    /// The mark for our Reload command.
    static func reloadMark() -> UserNavigationMark {
        UserNavigationMark(kind: .reload, at: ProcessInfo.processInfo.systemUptime)
    }

    /// The mark for our Back/Forward to `item`; nil when there is none.
    static func historyMark(to item: WKBackForwardListItem?) -> UserNavigationMark? {
        guard let item else { return nil }
        return UserNavigationMark(kind: .history, at: ProcessInfo.processInfo.systemUptime, target: item.url)
    }
    /// The user said "Send": the decision being re-run lets the form go.
    var resubmitApproved = false
    /// WebKit's answer for a re-send waiting on the question. WebKit
    /// requires it to be called: closing the tab answers it with cancel.
    var pendingResubmit: ((WKNavigationActionPolicy) -> Void)?

    /// Answers a waiting re-send question with "don't send".
    func cancelPendingResubmit() {
        guard let handler = pendingResubmit else { return }
        pendingResubmit = nil
        resubmitGate.answered(send: false)
        handler(.cancel)
    }
    /// The next navigation counts as a visit even though WebKit reports it as
    /// .other: a new tab opened by a link click, our https retry of a
    /// countable navigation, "Continue to HTTP Site".
    var nextNavigationCountable = false
    /// Host of the page that opened this tab (target=_blank, window.open):
    /// the site a download consent question names until the tab has a page.
    var openerHost: String?
    /// Host of the iframe that started the current main-frame navigation
    /// (target=_top, top.location), nil when the page itself did. A file that
    /// navigation turns into is asked about for that frame, not the page.
    var navigationInitiator: String?

    /// HTTPS-only: hosts this tab is trying over https right now, mapped to
    /// the http URL to offer if the secure attempt fails.
    /// The original request is kept so "Continue" re-sends it as it was.
    var httpsAttempts: [String: URLRequest] = [:]
    /// An "insecure site" question waiting for this tab to be selected.
    /// Dropped by any newer navigation in the tab.
    var pendingHTTPPrompt: URLRequest?
    /// Limits how often a page can make this tab ask (see HTTPPromptGate).
    var httpPromptGate = HTTPPromptGate()

    /// `https://paypal.com@evil.com`: the address the user chose to open
    /// anyway (its next decision goes through once), a question waiting for
    /// this tab to be selected (`typed` keeps a typed load's standing), and
    /// the per-site limit on asking (a page can't loop the sheet).
    var approvedUserInfoURL: URL?
    /// Link tracking protection: the clean address being loaded instead, and
    /// what was taken out of it (shown in Site Info once that page commits).
    var pendingStripped: LinkTracking.Cleaned?
    /// The clean load counts for history as the one it replaced would have
    /// (taken by the decision for exactly `pendingStripped`'s address).
    var pendingStrippedCountable = false
    var strippingLoopGuard = LinkTracking.LoopGuard()
    /// A page opened this tab from the user's click; true until its first page commits.
    var openedByClick = false
    /// Main-frame policy decisions so far: a re-issue waiting for the page's
    /// answer is dropped when a newer navigation came meanwhile.
    var mainFrameDecisions = 0
    private(set) var strippedOnPage: [String] = []
    var pendingUserInfoPrompt: (url: URL, typed: Bool)?
    var userInfoPromptGate = HTTPPromptGate()

    /// True while this tab shows our own start page (local HTML). Cleared by
    /// the first navigation to anything else.
    var showsStartPage = false
    /// Reader page for this tab while Reader is up (closes on the next commit).
    var readerHTML: String?
    /// The page on screen read like an article when it finished loading.
    var readerAvailable = false
    /// Reader's own text size (⌘+ / ⌘− while it is up), kept per tab.
    var readerZoom: CGFloat = 1
    /// The address Reader was opened on (its #fragment may change, not the rest).
    var readerURL: URL?
    /// Main-frame commits so far: a Reader answer for an older document is dropped.
    var readerCommits = 0
    /// Bumped by every load the tab starts and every navigation decision held
    /// for the blocker's rules: when the rules come in, only the newest of
    /// them goes ahead (a typed address beats a link clicked before it).
    var navigationTicket = 0
    /// URL of the page actually on screen (set when a main-frame navigation
    /// commits). `url` already points at an in-flight navigation, while
    /// `hasOnlySecureContent` and `serverTrust` still describe this page.
    var committedURL: URL?

    /// What the page captures now (camera / microphone), from WebKit.
    var captureStatus: MediaCaptureStatus {
        if MediaTestHooks.neverGrant, let captureOverrideForTest { return captureOverrideForTest }
        guard let wv = liveWebView else { return .idle }
        func map(_ s: WKMediaCaptureState) -> CaptureState {
            switch s {
            case .active: return .active
            case .muted: return .paused
            case .none: return .none
            @unknown default: return .active   // unknown: show it, never hide a device in use
            }
        }
        return MediaCaptureStatus(camera: map(wv.cameraCaptureState), microphone: map(wv.microphoneCaptureState))
    }

    /// Test aid (`--media-test`): headless WebKit never captures, so the
    /// test sets the state WebKit would report; `setCapture` updates it.
    /// Ignored unless the media test runs (`MediaTestHooks.neverGrant`).
    var captureOverrideForTest: MediaCaptureStatus?

    /// Pauses, resumes or stops capture (nil: leave that device alone).
    func setCapture(camera: CaptureState?, microphone: CaptureState?) {
        func map(_ s: CaptureState) -> WKMediaCaptureState {
            switch s { case .active: return .active; case .paused: return .muted; case .none: return .none }
        }
        MediaTestHooks.onSetCapture?(self, camera, microphone)
        if let camera { if camera == .paused { capturePausedByUser.insert(.camera) } else { capturePausedByUser.remove(.camera) } }
        if let microphone { if microphone == .paused { capturePausedByUser.insert(.microphone) } else { capturePausedByUser.remove(.microphone) } }
        if MediaTestHooks.neverGrant, var o = captureOverrideForTest {
            if let camera { o.camera = camera }
            if let microphone { o.microphone = microphone }
            captureOverrideForTest = o
            onChange?()
            return
        }
        guard let wv = liveWebView else { return }
        if let camera { wv.setCameraCaptureState(map(camera)) }
        if let microphone { wv.setMicrophoneCaptureState(map(microphone)) }
    }

    /// Snapshot for `SuspensionPolicy`. Camera/mic capture counts as media.
    func activity(id: Int, isCurrent: Bool) -> TabActivity {
        let wv = liveWebView
        let capturing = captureStatus.isCapturing
        // Opener and popup talk to each other (OAuth): both stay awake.
        let now = Date()
        func live(_ t: Tab) -> Bool { t.liveWebView != nil && (t.linkedUntil.map { $0 > now } ?? false) }
        let linked = popups.allObjects.contains(where: live) || (live(self) && opener?.liveWebView != nil)
        return TabActivity(id: id, isCurrent: isCurrent, isSuspended: wv == nil,
                           isLoading: wv?.isLoading ?? false, isPlayingMedia: capturing || linked, isPinned: isPinned, isPostResult: lastNavigationWasPost,
                           lastActive: lastActive)
    }

    /// Tears the web view down, keeping URL, title and back/forward state.
    /// Skips tabs playing media or holding unsent input (checked asynchronously).
    /// `canSleep` is re-checked right before teardown: the user may have
    /// switched to this tab while the async checks ran.
    func suspend(canSleep: @escaping () -> Bool, completion: ((Bool) -> Void)? = nil) {
        // A crashed tab has no process to free, and its notice or pending
        // reload would be lost.
        guard let wv = liveWebView, !lastNavigationWasPost, !reloadOnSelect, crashNotice == nil else { completion?(false); return }
        wv.requestMediaPlaybackState { [weak self] state in
            // A video in Picture in Picture (even paused) would lose its
            // window: WebKit's flag sees its main video (an embedded
            // player's too); the page probe below sees the top document's.
            // tearDown closes it anyway if both miss it.
            guard let self, self.liveWebView === wv, state != .playing, !Self.isPictureInPictureActive(wv), canSleep() else {
                completion?(false); return
            }
            // Typed-but-unsent input would be lost, and a video in Picture
            // in Picture (the page's own view of it, in case WebKit's flag
            // goes away) would lose its window: keep those tabs awake. Runs in the isolated agent world; a page can only
            // make itself look "dirty" (stays awake), never force a suspension.
            wv.evaluateJavaScript(Self.keepsAwakeJS, in: nil, in: Tab.agentWorld) { [weak self] result in
                let dirty = (try? result.get()) as? Bool ?? true
                guard let self, !dirty, canSleep() else { completion?(false); return }
                self.tearDown(wv, completion: completion)
            }
        }
    }

    static let keepsAwakeJS = """
    (() => {
      if (document.pictureInPictureElement) return true;
      const skip = new Set(['hidden', 'submit', 'button', 'reset', 'image', 'file']);
      for (const e of document.querySelectorAll('input, textarea')) {
        if (e.tagName === 'INPUT' && skip.has(e.type)) continue;
        if (e.type === 'checkbox' || e.type === 'radio') { if (e.checked !== e.defaultChecked) return true; continue; }
        if (e.value !== e.defaultValue) return true;
      }
      const a = document.activeElement;
      return !!(a && a.isContentEditable);
    })()
    """

    private func tearDown(_ wv: WKWebView, completion: ((Bool) -> Void)?) {
        guard liveWebView === wv, !wv.isLoading else { completion?(false); return }
        refuseWaitingQuestion() // its page is going to sleep
        // Backstop: no floating video outlives the web view it came from.
        wv.closeAllMediaPresentations()
        savedURL = wv.url ?? committedURL ?? savedURL
        savedTitle = title
        savedState = wv.interactionState
        observations = []
        audioObserver = nil
        wv.stopLoading()
        wv.navigationDelegate = nil
        wv.uiDelegate = nil
        wv.removeFromSuperview()
        liveWebView = nil
        committedURL = nil
        unresponsive.becameResponsive()
        onChange?()
        Tab.postAudioChanged() // asleep, it plays nothing
        completion?(true)
    }

    /// What ⌘⇧T needs to bring a closed tab back, history included.
    struct Closed {
        let index: Int
        let url: URL?
        let title: String?
        let state: Any?
        /// Muted tabs come back muted (Reopen Closed Tab, Duplicate Tab).
        var muted = false
        /// Pinned tabs come back pinned (Reopen Closed Tab, session restore).
        var pinned = false
        /// Which closed tab Search Tabs reopens, and when it closed (its order there).
        var id = UUID()
        var closedAt = Date()
        /// The group it was in, so it comes back into it (name and color
        /// too, for when the group is gone). Memory only, like the rest.
        var group: ClosedGroup?
        /// Set on every tab that Close Group closed together: one ⇧⌘T brings them all back.
        var batch: UUID?
    }

    struct ClosedGroup {
        let id: UUID
        let info: SessionSnapshot.GroupEntry
    }

    /// Captures this tab for "Reopen Closed Tab" (kept in memory only).
    func closedSnapshot(index: Int) -> Closed {
        // A POST result restored from history could re-send the form: keep
        // only the URL. `committedWasPost` covers the page still on screen
        // while a newer load hasn't committed (`lastNavigationWasPost` has
        // already flipped then).
        if lastNavigationWasPost || committedWasPost { return Closed(index: index, url: url, title: displayTitle, state: nil, muted: isMuted, pinned: isPinned) }
        // url/title fall back to the crashed page's when WebKit forgot them.
        if let wv = liveWebView { return Closed(index: index, url: url, title: title, state: wv.interactionState, muted: isMuted, pinned: isPinned) }
        return Closed(index: index, url: savedURL, title: savedTitle, state: savedState, muted: isMuted, pinned: isPinned)
    }

    @discardableResult
    private func resume() -> WKWebView {
        let wv = makeWebView()
        liveWebView = wv
        // savedURL/savedTitle stay as fallbacks for the strip and address bar
        // until the restored page commits (`pageCommitted`).
        let state = savedState, url = savedURL
        savedState = nil
        // Local HTML (start page) has no URL to come back to: show the start page.
        let isWebPage = url.map { ["http", "https"].contains($0.scheme?.lowercased() ?? "") } ?? false
        // A file from Open File… comes back loaded afresh with read access
        // to it alone (a saved back list would hand WebKit a file: entry
        // without it): its back list is lost, the page isn't.
        let isFile = LocalFile.canOpen(url)
        showsStartPage = !isWebPage && !isFile
        guard isWebPage || isFile else { showStartPage(in: wv); return wv }
        ContentBlocker.shared.attach(to: wv.configuration.userContentController) { [weak self, weak wv] in
            guard let self, let wv, self.liveWebView === wv else { return }
            if isFile, let url { self.loadFile(url, in: wv) }
            else if let state { wv.interactionState = state }
            else if let url { wv.load(URLRequest(url: url)) }
        }
        return wv
    }

    func load(_ url: URL?) {
        flushSuppressedDialogs() // WebKit holds the load behind a waiting dialog
        let wv = webView
        // A file: URL Open File… doesn't open shows the start page.
        let url = url.flatMap { $0.isFileURL && !LocalFile.canOpen($0) ? nil : $0 }
        showsStartPage = url == nil
        guard let url else { return showStartPage(in: wv) }
        navigationTicket += 1
        let ticket = navigationTicket
        ContentBlocker.shared.attach(to: wv.configuration.userContentController) { [weak self, weak wv] in
            guard let self, let wv, self.liveWebView === wv, self.navigationTicket == ticket else { return }
            if url.isFileURL { self.loadFile(url, in: wv) } else { wv.load(URLRequest(url: url)) }
        }
    }

    /// A local file (Open File…), with read access to it alone; any other
    /// file: URL loads nothing. The only way a file: page commits: the
    /// navigation policy lets through just the file named here
    /// (`expectedFile`) and reissues Back/Forward and Reload to a file
    /// through this (OpenFile.swift).
    func loadFile(_ url: URL, in wv: WKWebView) {
        guard LocalFile.canOpen(url) else { return }
        let file = LocalFile.readAccess(for: url)
        expectedFile = file
        wv.loadFileURL(file, allowingReadAccessTo: file)
    }

    /// The file `loadFile` is loading, until its policy decision.
    var expectedFile: URL?
    /// Test aid (--openfile-test): file navigations the policy reissued through loadFile.
    var fileReissuesForTest = 0
    /// Test aid (--openfile-test): #fragment jumps and Back/Forward let through within the file on screen.
    var fileFragmentJumpsForTest = 0
    /// Test aid (--openfile-test): such jumps that started a load after all, stopped.
    var fileJumpLoadsStoppedForTest = 0
    /// The last main-frame file navigation let through as staying in the
    /// file on screen (OpenFile.swift), until the next main-frame decision
    /// or load start.
    var sameFileJump: URL?

    /// The start page (local HTML, nothing from the network: its CSP allows
    /// no loads) shows at once, also while the blocker's rules compile; it
    /// then says how many rules are in. Web loads wait for the rules
    /// (`load`, and `BlockingGate` for the page's own links).
    private func showStartPage(in wv: WKWebView) {
        let ready = ContentBlocker.shared.isReady
        navigationTicket += 1 // a load or a link still waiting for the rules is dropped
        wv.loadHTMLString(StartPage.html(rules: ready ? ContentBlocker.shared.totalRuleCount : nil, isPrivate: isPrivate), baseURL: nil)
        ContentBlocker.shared.attach(to: wv.configuration.userContentController) { [weak self, weak wv] in
            guard !ready, let self, let wv, self.liveWebView === wv else { return }
            self.setStartPageRulesText(StartPage.rulesText(ContentBlocker.shared.totalRuleCount))
        }
    }

    /// Rewrites the rules line of the start page this tab shows (nothing
    /// if it shows another page).
    func setStartPageRulesText(_ text: String) {
        guard showsStartPage, let wv = liveWebView,
              let data = try? JSONSerialization.data(withJSONObject: [StartPage.rulesID, text]) else { return }
        let js = "var a = \(String(decoding: data, as: UTF8.self)); var e = document.getElementById(a[0]); if (e && document.URL === \"about:blank\") e.textContent = a[1];"
        wv.evaluateJavaScript(js, in: nil, in: .defaultClient) { _ in }
    }

    /// A main-frame navigation committed: the page now on screen is the one
    /// the last decision was for.
    func blockingCommitted() {
        blockingOff = BlockingExceptions.site(committedURL).flatMap { pendingBlocking[$0] } ?? false
        pendingBlocking = [:]
        skipBlockingSite = nil
    }

    /// Loads local HTML (benchmark pages) once the blocker rules are attached.
    func load(html: String) {
        let wv = webView
        ContentBlocker.shared.attach(to: wv.configuration.userContentController) {
            wv.loadHTMLString(html, baseURL: nil)
        }
    }

    /// Reads a sanitized snapshot of the page from the isolated agent world.
    func snapshot(completion: @escaping (Result<String, Error>) -> Void) {
        guard let js = PageScripts.source("snapshot") else {
            completion(.failure(NSError(domain: "zerosoft", code: 1, userInfo: [NSLocalizedDescriptionKey: "snapshot.js missing"])))
            return
        }
        webView.evaluateJavaScript(js, in: nil, in: Tab.agentWorld) { result in
            switch result {
            case .success(let value): completion(.success(value as? String ?? "{}"))
            case .failure(let error): completion(.failure(error))
            }
        }
    }
}

/// Address bar input: URL if it looks like one, otherwise a private search.
enum Omnibox {
    static func url(for input: String) -> URL? {
        let s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if let u = URL(string: s), let scheme = u.scheme, ["http", "https"].contains(scheme.lowercased()), u.host != nil { return u }
        if !s.contains(" "), s.contains("."), let u = URL(string: "https://" + s), u.host != nil { return u }
        var c = URLComponents(string: "https://duckduckgo.com/")!
        c.queryItems = [URLQueryItem(name: "q", value: s)]
        return c.url
    }
}
