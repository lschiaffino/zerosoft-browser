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

    /// Lists converted from Adblock Plus syntax (`FilterList`), bundled as
    /// text with their license header. Compiled once per file content and
    /// converter version, then looked up from WebKit's store on later launches.
    /// Each one is its own compiled list (WebKit's limit is per list), with
    /// the other lists' exceptions appended: as in Adblock Plus, a `@@` in
    /// one list lets through what another blocks.
    static let filterLists = ["easyprivacy", "easylist"]
    /// Lists whose element hiding (`##`, `CosmeticFilters`) is compiled
    /// too: the site-specific part as `<name>-hiding`, the generic part as
    /// `<name>-generic` when `genericHiding` is on. Lists apart, so their
    /// ignore-previous-rules (`$generichide`, `$elemhide`) never reach the
    /// network rules.
    static let hidingLists = ["easylist"]
    /// Generic element hiding puts ~13,600 selectors into every page's style
    /// sheets: about +2 MB per page process measured (+13% with 1 tab,
    /// +15% with 5), over the 5% memory bar, so it's off unless the
    /// `contentBlocker.genericHiding` default is set (or a test asks).
    /// Site-specific hiding only reaches its own sites' pages.
    var genericHiding = UserDefaults.standard.bool(forKey: "contentBlocker.genericHiding")
    /// Prefix of the compiled filter lists' identifiers in the store.
    static let filterPrefix = "zerosoft-filter-"
    /// A list that didn't compile is not tried again on every launch (each
    /// try holds the first pages); a new list or converter gets a new try.
    static let failedKey = "contentBlocker.failedFilterLists"
    /// A failure is remembered for this macOS build only: a WebKit update
    /// gets a new try.
    static func failureKey(_ identifier: String) -> String {
        identifier + " " + ProcessInfo.processInfo.operatingSystemVersionString
    }
    private(set) var filterRuleLists: [WKContentRuleList] = []
    /// Rules per filter list, and how many filters each one skipped (only
    /// known when it was converted in this launch).
    private(set) var filterInfo: [String: (rules: Int, skipped: Int?)] = [:]
    /// Lists still compiling; pages wait for them until the watchdog
    /// (`compileTimeout`) leaves the missing ones out for this launch.
    private var progress = CompileProgress([])
    var compileTimeout = CompileProgress.timeout
    /// Lists that didn't answer in time (off until the next launch).
    var timedOutLists: [String] { progress.timedOut }
    /// e2e (`--watchdog-test`): lists whose compile never answers.
    var hangForTest: Set<String> = []
    /// Lists this launch compiles or looks up, and each filter list's store
    /// identifier (known once its file is hashed).
    private var expected: [String] = []
    private var identifiers: [String: String] = [:]
    /// Lists handed to WebKit (lookup or compile) that may hang there; only
    /// those count toward being skipped after hanging.
    private var inWebKit: Set<String> = []
    /// The deadline passed with the starter list still out: pages keep
    /// waiting, and start pages say so (`onStarterStuck`).
    private(set) var starterStuck = false
    var onStarterStuck: (() -> Void)?
    /// Lists that answered in time but aren't in (failed, unreadable, or
    /// skipped after failing before).
    var failedLists: [String] {
        let loaded = Set(filterInfo.keys).union(ruleList != nil ? ["starter"] : [])
        return expected.filter { !loaded.contains($0) && !progress.timedOut.contains($0) && !progress.pending.contains($0) }
    }
    /// Timeouts in a row per list identifier, across launches.
    static let timeoutsKey = "contentBlocker.timeouts"
    /// Failures and timeouts are remembered only for the real store: a test
    /// run (fresh store, hung lists) must never make the app skip a list.
    private var remembersFailures: Bool { testRules.isEmpty && hangForTest.isEmpty && AppSettings.testSuite == nil }

    private func recordFailure(_ identifier: String) {
        guard remembersFailures else { return }
        let failed = UserDefaults.standard.stringArray(forKey: Self.failedKey) ?? []
        UserDefaults.standard.set(Array((failed + [Self.failureKey(identifier)]).suffix(8)), forKey: Self.failedKey)
    }

    /// The list answered: it isn't hanging, its timeout count starts over.
    private func clearTimeouts(_ identifier: String) {
        guard remembersFailures, var counts = UserDefaults.standard.dictionary(forKey: Self.timeoutsKey) as? [String: Int],
              counts.removeValue(forKey: Self.failureKey(identifier)) != nil else { return }
        UserDefaults.standard.set(counts, forKey: Self.timeoutsKey)
    }

    /// `--tracker-bench --blocking none|starter`: which lists to compile
    /// (a measurement only; the app always compiles them all).
    var skipStarter = false
    var skipFilterLists = false

    func prepare() {
        let filters = skipFilterLists ? [] : Self.filterLists
        let parts: [CosmeticFilters.Part] = genericHiding ? [.siteSpecific, .generic] : [.siteSpecific]
        let hiding = skipFilterLists ? [] : Self.hidingLists.flatMap { name in parts.map { (name, $0) } }
        let hidingNames = hiding.map { $0.0 + ($0.1 == .generic ? "-generic" : "-hiding") }
        expected = (skipStarter ? [] : ["starter"]) + filters + hidingNames
        progress = CompileProgress(expected)
        if progress.isFinished { return finish() }
        DispatchQueue.main.asyncAfter(deadline: .now() + compileTimeout) { [weak self] in self?.timeOut() }
        // A generic list compiled while the default was on isn't kept.
        if !genericHiding {
            for name in Self.hidingLists { removeStale(name: name + "-generic", keeping: "") }
        }
        for name in filters { prepareFilterList(name) }
        for (name, part) in hiding { prepareFilterList(name, hiding: part) }
        if skipStarter || hangForTest.contains("starter") { return }
        guard let url = AppResources.url(forResource: "blocklist", withExtension: "json"),
              let json = try? String(contentsOf: url, encoding: .utf8) else {
            lastError = "blocklist.json missing"; NSLog("content blocker: blocklist.json missing")
            return listDone("starter")
        }
        var source = json
        let identifier = testRules.isEmpty ? "zerosoft-starter-v1" : Self.testIdentifier
        // The embedded-credentials rules go last: nothing in this list
        // comes after them to let a load through.
        if let base = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [Any],
           let data = try? JSONSerialization.data(withJSONObject: base + testRules + EmbeddedCredentials.rules) {
            source = String(decoding: data, as: UTF8.self)
        } else {
            NSLog("content blocker: blocklist.json didn't parse; compiled as is, without the embedded-credentials rules")
        }
        ruleCount = (try? JSONSerialization.jsonObject(with: Data(source.utf8)) as? [Any])?.count ?? 0
        store.compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: source) { [weak self] list, error in
            guard let self else { return }
            guard self.progress.awaits("starter") else { return NSLog("content blocker: the starter list answered after the deadline; next launch") }
            if let error { self.lastError = error.localizedDescription; NSLog("content blocker: \(error)") }
            self.ruleList = list
            self.listDone("starter")
        }
    }

    /// Looks the compiled list up by the digest of its file and the files
    /// whose exceptions it takes; converts and
    /// compiles it (off the main thread) only when it isn't in the store
    /// yet, then drops older versions of it.
    private func prepareFilterList(_ file: String, hiding: CosmeticFilters.Part? = nil) {
        let name = hiding.map { file + ($0 == .generic ? "-generic" : "-hiding") } ?? file
        if hangForTest.contains(name) { return }
        guard let url = AppResources.url(forResource: file, withExtension: "txt") else {
            NSLog("content blocker: \(file).txt missing"); return listDone(name)
        }
        // Element hiding takes no other list's exceptions.
        let peerURLs = hiding != nil ? [] : Self.filterLists.filter { $0 != file }.compactMap { AppResources.url(forResource: $0, withExtension: "txt") }
        DispatchQueue.global(qos: .userInitiated).async {
            // Mapped, not read: on a launch that finds the compiled list,
            // the files are only hashed, and mapped pages aren't kept as
            // the app's memory.
            let data = (try? Data(contentsOf: url, options: .alwaysMapped)) ?? Data()
            let peers = peerURLs.map { (try? Data(contentsOf: $0, options: .alwaysMapped)) ?? Data() }
            // A new version of any of them is a new list.
            // The hiding converter has its own version, in the identifier.
            let version = (hiding.map { "h\(CosmeticFilters.converterVersion)\($0.rawValue)" } ?? "") + FilterList.digest([data] + peers)
            let identifier = FilterList.storeBase(prefix: Self.filterPrefix, name: name, version: version)
            DispatchQueue.main.async {
                self.identifiers[name] = identifier
                self.inWebKit.insert(name)
                let failed = UserDefaults.standard.stringArray(forKey: Self.failedKey) ?? []
                if data.isEmpty || failed.contains(Self.failureKey(identifier)) {
                    NSLog("content blocker: \(name) skipped (\(data.isEmpty ? "unreadable" : "failed to compile before"))")
                    return self.listDone(name)
                }
                self.store.getAvailableContentRuleListIdentifiers { ids in
                    guard let found = ids?.first(where: { FilterList.ruleCount($0, base: identifier) != nil }) else {
                        return self.convertAndCompile(name, hiding: hiding, data: data, peers: peers, identifier: identifier)
                    }
                    self.store.lookUpContentRuleList(forIdentifier: found) { cached, _ in
                        guard let cached else { return self.convertAndCompile(name, hiding: hiding, data: data, peers: peers, identifier: identifier) }
                        self.clearTimeouts(identifier)
                        guard self.progress.awaits(name) else { return NSLog("content blocker: \(name) answered after the deadline; next launch") }
                        self.filterRuleLists.append(cached)
                        self.filterInfo[name] = (FilterList.ruleCount(found, base: identifier) ?? 0, nil)
                        self.listDone(name)
                    }
                }
            }
        }
    }

    private func convertAndCompile(_ name: String, hiding: CosmeticFilters.Part?, data: Data, peers: [Data], identifier: String) {
        DispatchQueue.global(qos: .userInitiated).async {
            let text = String(decoding: data, as: UTF8.self)
            let json: String?, count: Int, skipped: Int
            if let hiding {
                let result = CosmeticFilters.convert(text, part: hiding)
                (json, count, skipped) = (result.json(), result.rules.count, result.skipped)
            } else {
                let result = FilterList.convert(text, sharingExceptionsOf: peers.map { String(decoding: $0, as: UTF8.self) })
                (json, count, skipped) = (result.json(), result.rules.count, result.skipped)
            }
            DispatchQueue.main.async {
                guard let json, count > 0 else {
                    NSLog("content blocker: \(name) converted to nothing"); return self.listDone(name)
                }
                // The rule count rides in the identifier, so a cached list
                // says how big it is without being read.
                let id = FilterList.storeIdentifier(base: identifier, ruleCount: count)
                let started = Date()
                self.store.compileContentRuleList(forIdentifier: id, encodedContentRuleList: json) { list, error in
                    // Bookkeeping happens late too: a stored list drops its old
                    // versions, a failure is remembered (no 45 s wait next launch).
                    if list != nil { self.clearTimeouts(identifier) }
                    guard self.progress.awaits(name) else {
                        if list != nil { self.removeStale(name: name, keeping: id) } else { self.recordFailure(identifier) }
                        return NSLog("content blocker: \(name) answered after the deadline (\(list != nil ? "in the store for the next launch" : "failed"))")
                    }
                    if let list {
                        self.filterRuleLists.append(list)
                        self.filterInfo[name] = (count, skipped)
                        print("content blocker: \(name) compiled, \(count) rules (\(skipped) filters skipped) in \(Int(Date().timeIntervalSince(started) * 1000)) ms")
                        self.removeStale(name: name, keeping: id)
                    } else {
                        NSLog("content blocker \(name): \(error?.localizedDescription ?? "no list")")
                        self.recordFailure(identifier)
                    }
                    self.listDone(name)
                }
            }
        }
    }

    /// Older compiled versions of a filter list (the list or the converter changed).
    private func removeStale(name: String, keeping id: String) {
        let prefix = Self.filterPrefix + name + "-v"
        store.getAvailableContentRuleListIdentifiers { [weak self] ids in
            for old in ids ?? [] where old.hasPrefix(prefix) && old != id {
                self?.store.removeContentRuleList(forIdentifier: old) { _ in }
            }
        }
    }

    private func listDone(_ name: String) {
        guard progress.done(name) else { return }
        finish()
    }

    /// The watchdog: lists still out after `compileTimeout` are left off
    /// for this launch, and the waiting pages go with the rules that are in.
    /// The starter list (the `user:pw@` rules) is waited for regardless.
    /// A list that hangs `CompileProgress.maxTimeouts` launches in a row is
    /// then skipped like a failed one (a new list file gets a new try).
    private func timeOut() {
        let finishedNow = progress.timeOut()
        let missing = progress.timedOut
        if progress.awaits("starter") {
            starterStuck = true
            NSLog("content blocker: the starter list hasn't answered in \(Int(compileTimeout)) s; pages keep waiting for it")
            onStarterStuck?()
        }
        guard !missing.isEmpty else { return }
        let note = "\(missing.map(CompileProgress.displayName).joined(separator: ", ")) didn't finish compiling"
        lastError = lastError.map { $0 + "; " + note } ?? note
        NSLog("content blocker: \(missing.joined(separator: ", ")) didn't finish compiling in \(Int(compileTimeout)) s; pages load without them")
        if remembersFailures {
            let ids = missing.filter { inWebKit.contains($0) }.compactMap { identifiers[$0] }.map(Self.failureKey)
            let counts = CompileProgress.countingTimeouts(UserDefaults.standard.dictionary(forKey: Self.timeoutsKey) as? [String: Int] ?? [:], timedOut: ids)
            UserDefaults.standard.set(counts, forKey: Self.timeoutsKey)
            for name in missing where inWebKit.contains(name) {
                guard let id = identifiers[name], (counts[Self.failureKey(id)] ?? 0) >= CompileProgress.maxTimeouts else { continue }
                NSLog("content blocker: \(name) hung \(CompileProgress.maxTimeouts) launches in a row; skipped until the list changes or macOS updates")
                recordFailure(id)
            }
        }
        if finishedNow { finish() }
    }

    private func finish() {
        finished = true
        let lists = attachedLists
        print("content blocker: \(ruleList != nil ? "ready" : "failed"), \(totalRuleCount) rules")
        for (controller, then) in pending {
            for list in lists { controller.add(list) }
            then()
        }
        pending.removeAll()
    }

    /// The starter list (with the test rules in a test run) and the filter lists.
    var allLists: [WKContentRuleList] { (ruleList.map { [$0] } ?? []) + filterRuleLists }
    /// What a web view gets: the blocking lists and the user's hidden items
    /// (HiddenItemsUI.swift). The shield looks at `allLists` only.
    var attachedLists: [WKContentRuleList] { allLists + (HiddenItemsManager.shared.ruleList.map { [$0] } ?? []) }

    /// Rules in every list that compiled.
    var totalRuleCount: Int {
        (ruleList == nil ? 0 : ruleCount) + filterInfo.values.map(\.rules).reduce(0, +)
    }

    /// Adds the rules, then calls `then` — first loads wait for the rules so
    /// nothing slips through while they compile.
    func attach(to controller: WKUserContentController, then: @escaping () -> Void) {
        if finished {
            for list in attachedLists { controller.add(list) }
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
        // The start page shows before the rules are compiled; a link on it
        // (or any load but about:) is decided once they're in the web view.
        if BlockingGate.mustWait(navigationAction.request.url, rulesReady: ContentBlocker.shared.isReady) {
            // Only the newest thing the tab was asked to load goes ahead: a
            // typed address, the start page, or another link since
            // this one cancels it; so does closing the tab.
            guard let tab = tabs.first(where: { $0.liveWebView === webView }) else { return decisionHandler(.cancel, preferences) }
            tab.navigationTicket += 1
            let ticket = tab.navigationTicket
            ContentBlocker.shared.attach(to: webView.configuration.userContentController) { [weak self, weak webView, weak tab] in
                guard let self, let webView, let tab, tab.navigationTicket == ticket, tab.liveWebView === webView,
                      self.tabs.contains(where: { $0 === tab }) else { return decisionHandler(.cancel, preferences) }
                self.decide(webView, navigationAction, preferences, decisionHandler)
            }
            return
        }
        decide(webView, navigationAction, preferences, decisionHandler)
    }

    private func decide(_ webView: WKWebView, _ navigationAction: WKNavigationAction, _ preferences: WKWebpagePreferences,
                        _ decisionHandler: @escaping (WKNavigationActionPolicy, WKWebpagePreferences) -> Void) {
        let url = navigationAction.request.url
        let isMain = navigationAction.targetFrame?.isMainFrame == true
        let isReload = navigationAction.navigationType == .reload
        // A local web archive (File ▸ Open File…) runs none of its scripts.
        if isMain, !LocalFile.allowsScripts(url) { preferences.allowsContentJavaScript = false }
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
                // Auto-Play for the new document: the site's choice, or
                // the Settings default (Stop Media with Sound unless changed).
                Self.setAutoplay(self.exceptions.autoplay.policy(forPage: url, fallback: Self.autoplayDefault), in: preferences)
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
        guard !ContentBlocker.shared.allLists.isEmpty else {
            // Still compiling: nothing to say yet (the first load waits for it).
            shieldLabel.stringValue = ContentBlocker.shared.isReady ? "shield off" : ""
            shieldLabel.toolTip = ContentBlocker.shared.isReady
                ? "Built-in blocking is unavailable: its rules didn't compile." + CompileProgress.shieldNote(unfinished: ContentBlocker.shared.timedOutLists) : nil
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
            + CompileProgress.shieldNote(unfinished: ContentBlocker.shared.timedOutLists)
    }

    /// What the popover shows about blocking on the tab's page; nil when the
    /// page has no site to turn it off for, or the rules never compiled.
    func blockingInfo(for tab: Tab) -> SiteInfo.Blocking? {
        guard !ContentBlocker.shared.allLists.isEmpty, Self.canTurnOffBlocking,
              BlockingExceptions.site(tab.committedURL) != nil else { return nil }
        return SiteInfo.Blocking(blocked: tab.blockedOnPage, off: tab.blockingOff,
                                 siteOff: exceptions.blocking.isOff(forPage: tab.committedURL), isPrivate: tab.isPrivate,
                                 stripped: tab.strippedOnPage)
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
        tab.userResend = Tab.reloadMark()
        wv.reload()
    }
}
