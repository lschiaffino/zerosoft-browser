import BrowserCore
import WebKit

/// Built-in tracker/ad blocking. Rules are compiled once into WebKit's
/// content-blocker bytecode and run inside the engine (no extension cost).
final class ContentBlocker {
    static let shared = ContentBlocker()
    private(set) var ruleList: WKContentRuleList?
    private(set) var ruleCount = 0
    private(set) var lastError: String?
    private var pending: [(WKUserContentController, () -> Void)] = []
    private var finished = false
    /// The rules are compiled (or failed): `attach` runs its closure at once.
    var isReady: Bool { finished }
    /// Extra rules for an e2e suite (`--blocking-test`), compiled under their
    /// own identifier so the real list on disk is never replaced by them.
    var testRules: [[String: Any]] = []
    static let testIdentifier = "zerosoft-test-rules"
    /// WebKit's store for the compiled rules. Test rules go to a throwaway
    /// folder, never next to the real list in ~/Library.
    private(set) lazy var store: WKContentRuleListStore = {
        guard !testRules.isEmpty else { return .default() }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zerosoft-test-rules-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return WKContentRuleListStore(url: dir) ?? .default()
    }()

    func prepare() {
        guard let url = AppResources.url(forResource: "blocklist", withExtension: "json"),
              let json = try? String(contentsOf: url, encoding: .utf8) else {
            lastError = "blocklist.json missing"; return
        }
        var source = json
        var identifier = "zerosoft-starter-v1"
        if !testRules.isEmpty, let base = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [Any],
           let data = try? JSONSerialization.data(withJSONObject: base + testRules) {
            source = String(decoding: data, as: UTF8.self)
            identifier = Self.testIdentifier
        }
        ruleCount = (try? JSONSerialization.jsonObject(with: Data(source.utf8)) as? [Any])?.count ?? 0
        store.compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: source) { [weak self] list, error in
            guard let self else { return }
            if let error { self.lastError = error.localizedDescription; NSLog("content blocker: \(error)") }
            self.ruleList = list
            self.finished = true
            print("content blocker: \(list != nil ? "ready" : "failed"), \(self.ruleCount) rules")
            for (controller, then) in self.pending {
                if let list { controller.add(list) }
                then()
            }
            self.pending.removeAll()
        }
    }

    /// Adds the rules, then calls `then` — first loads wait for the rules so
    /// nothing slips through while they compile.
    func attach(to controller: WKUserContentController, then: @escaping () -> Void) {
        if finished {
            if let ruleList { controller.add(ruleList) }
            then()
        } else {
            pending.append((controller, then))
        }
    }
}

extension BrowserWindowController {
    /// WebKit SPI on `WKWebpagePreferences`: content blockers on or off for
    /// the document a navigation loads (Safari's "Reload Without Content
    /// Blockers"). Bound to that document, so the page still on screen keeps
    /// its rules while it navigates, and a cancelled navigation changes
    /// nothing. Without it, the switch isn't offered.
    static let contentBlockersSetter = NSSelectorFromString("_setContentBlockersEnabled:")
    static var canTurnOffBlocking: Bool { WKWebpagePreferences().responds(to: contentBlockersSetter) }

    static func setContentBlockers(enabled: Bool, in preferences: WKWebpagePreferences) {
        guard preferences.responds(to: contentBlockersSetter) else { return }
        typealias Setter = @convention(c) (AnyObject, Selector, Bool) -> Void
        let imp = preferences.method(for: contentBlockersSetter)
        unsafeBitCast(imp, to: Setter.self)(preferences, contentBlockersSetter, enabled)
    }

    /// WebKit calls this variant (rather than the one without preferences)
    /// when the delegate has it: the same decision, plus blocking for the
    /// new page when it is allowed in the main frame.
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 preferences: WKWebpagePreferences,
                 decisionHandler: @escaping (WKNavigationActionPolicy, WKWebpagePreferences) -> Void) {
        let url = navigationAction.request.url
        let isMain = navigationAction.targetFrame?.isMainFrame == true
        let isReload = navigationAction.navigationType == .reload
        self.webView(webView, decidePolicyFor: navigationAction) { [weak self, weak webView] policy in
            if isMain, let self, let webView, let tab = self.tabs.first(where: { $0.liveWebView === webView }) {
                // A Reload Without Blocking that doesn't load (form question
                // declined, cancelled) is not kept for a later load.
                guard policy == .allow else { tab.skipBlockingSite = nil; return decisionHandler(policy, preferences) }
                let site = BlockingExceptions.site(url)
                // Only the reload itself takes it, and uses it up: a page's
                // own navigation racing it (or waiting behind a form
                // question) is blocked as usual.
                let once = isReload && site != nil && tab.skipBlockingSite == site
                if isReload { tab.skipBlockingSite = nil }
                let off = Self.canTurnOffBlocking && (once || self.exceptions.blocking.isOff(forPage: url))
                Self.setContentBlockers(enabled: !off, in: preferences)
                if let site = BlockingExceptions.site(url) { tab.pendingBlocking[site] = off }
            }
            decisionHandler(policy, preferences)
        }
    }

    /// WebKit SPI (`WKNavigationDelegatePrivate`): a content rule list acted
    /// on a load in `webView`. Only counted, for the site info popover; the
    /// URL is not kept. Without the SPI the count stays 0.
    @objc(_webView:contentRuleListWithIdentifier:performedAction:forURL:)
    func contentRuleList(_ webView: WKWebView, identifier: NSString?, performedAction action: NSObject?, for url: NSURL?) {
        guard let action, action.responds(to: NSSelectorFromString("blockedLoad")),
              (action.value(forKey: "blockedLoad") as? Bool) == true,
              let tab = tabs.first(where: { $0.liveWebView === webView }) else { return }
        tab.blockedOnPage = BlockingStatus.adding(tab.blockedOnPage)
        if tab === current { syncShieldLabel() }
    }

    /// The toolbar's shield: what blocking did on the page in front
    /// ("shield 3"), "shield off" where the user turned it off (or the rules
    /// never compiled), nothing on the start page.
    func syncShieldLabel() {
        guard ContentBlocker.shared.ruleList != nil else {
            // Still compiling: nothing to say yet (the first load waits for it).
            shieldLabel.stringValue = ContentBlocker.shared.isReady ? "shield off" : ""
            shieldLabel.toolTip = ContentBlocker.shared.isReady ? "Built-in blocking is unavailable: its rules didn't compile." : nil
            return
        }
        guard let tab = current, let info = blockingInfo(for: tab) else {
            shieldLabel.stringValue = ""
            shieldLabel.toolTip = nil
            return
        }
        let shown = min(info.blocked, BlockingStatus.maxShown)
        shieldLabel.stringValue = info.off ? "shield off" : "shield \(shown)\(info.blocked > BlockingStatus.maxShown ? "+" : "")"
        shieldLabel.toolTip = BlockingStatus.summary(blocked: info.blocked, off: info.off, siteOff: info.siteOff, isPrivate: info.isPrivate)
            + " Site Info (the button before the address) turns it off or on."
    }

    /// What the popover shows about blocking on the tab's page; nil when the
    /// page has no site to turn it off for, or the rules never compiled.
    func blockingInfo(for tab: Tab) -> SiteInfo.Blocking? {
        guard ContentBlocker.shared.ruleList != nil, Self.canTurnOffBlocking,
              BlockingExceptions.site(tab.committedURL) != nil else { return nil }
        return SiteInfo.Blocking(blocked: tab.blockedOnPage, off: tab.blockingOff,
                                 siteOff: exceptions.blocking.isOff(forPage: tab.committedURL), isPrivate: tab.isPrivate)
    }

    /// Turns blocking off or back on for the site of the tab's page (this
    /// window's set: normal windows share one, a private window has its
    /// own) and reloads the page, whose navigation decision applies it.
    /// The switch follows what the page on screen loaded with: a page still
    /// unblocked after another tab turned the site back on offers Turn On.
    /// Other tabs on the site follow on their next load.
    func toggleBlocking(in tab: Tab) {
        siteInfoPopoverClose()
        guard let url = tab.committedURL, BlockingExceptions.site(url) != nil else { return }
        let off = !tab.blockingOff
        exceptions.blocking.set(off: off, forPage: url)
        NotificationCenter.default.post(name: SiteInfo.exceptionsChanged, object: nil)
        // The ⌘R path: a form result asks before sending again (the user's
        // reload), a crashed or frozen page is handled as it is there.
        reloadPage(tab)
    }

    /// View ▸ Reload Without Blocking: this page once, with everything
    /// allowed; the next load (⌘R included) is blocked again. The site's
    /// setting doesn't change.
    @objc func reloadWithoutBlocking(_ sender: Any?) {
        guard let tab = current, canReloadWithoutBlocking(tab), let site = BlockingExceptions.site(tab.committedURL) else { return }
        siteInfoPopoverClose()
        tab.skipBlockingSite = site
        reloadPage(tab)
    }

    /// Offered for a web page that loaded with blocking on (not a crashed or
    /// frozen one: those reload through their own panel or bar).
    func canReloadWithoutBlocking(_ tab: Tab) -> Bool {
        guard tab.crashNotice == nil, !tab.unresponsive.isUnresponsive, let info = blockingInfo(for: tab) else { return false }
        return !info.off
    }

    /// Reloads for a blocking change: the ⌘R path (a form result asks
    /// before sending again; a crashed or frozen page takes its own way),
    /// but a page still loading is loaded again, not stopped.
    func reloadPage(_ tab: Tab) {
        if tab === current, tab.crashNotice != nil || tab.unresponsive.isUnresponsive { reload(nil); return }
        guard let wv = tab.liveWebView else { return }
        tab.flushSuppressedDialogs()
        tab.userResend = .init(kind: .reload)
        wv.reload()
    }
}
