import AppKit
import WebKit
import BrowserCore

/// Page scripts from Resources, with the shared visibility filter
/// (visible.js) spliced in where a script asks for it.
enum PageScripts {
    static let marker = "/*@zs-visible@*/"
    private static var cache: [String: String] = [:]

    static func source(_ name: String) -> String? {
        if let s = cache[name] { return s }
        guard let url = AppResources.url(forResource: name, withExtension: "js"),
              var js = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        if js.contains(marker) {
            guard let v = AppResources.url(forResource: "visible", withExtension: "js"),
                  let shared = try? String(contentsOf: v, encoding: .utf8) else { return nil }
            js = js.replacingOccurrences(of: marker, with: shared)
        }
        cache[name] = js
        return js
    }

    /// Cheap "does this read like an article?" check after each load (the
    /// Reader button): Readability's isProbablyReaderable. Isolated world.
    static let readerProbe = """
    (() => {
      const unlikely = /-ad-|banner|breadcrumbs|combx|comment|community|disqus|extra|foot|header|menu|remark|rss|shoutbox|sidebar|sponsor|ad-break|agegate|pagination|pager|popup/i;
      const ok = /and|article|body|column|main|shadow/i;
      let score = 0;
      for (const n of document.querySelectorAll('p, pre, article')) {
        if (n.checkVisibility && !n.checkVisibility({ opacityProperty: true, visibilityProperty: true })) continue;
        const m = (typeof n.className === 'string' ? n.className : '') + ' ' + (n.id || '');
        if (unlikely.test(m) && !ok.test(m)) continue;
        if (n.closest('li')) continue;
        const len = n.textContent.trim().length;
        if (len < 140) continue;
        score += Math.sqrt(len - 140);
        if (score > 20) return true;
      }
      return false;
    })();
    """
}

/// The Reader page over the tab: our own escaped HTML (ReaderHTML), in a web
/// view with JavaScript off, no cookies or storage (a non-persistent store
/// of its own) and the tracker rules attached. Its only navigation is that
/// HTML; a link clicked in it goes back to the window (`onLink`).
final class ReaderView: NSView, WKNavigationDelegate, WKUIDelegate {
    let webView: WKWebView
    private(set) var shownHTML: String?
    private var rulesAttached = false
    private var rulesReady = false
    /// A link the user clicked, with the click's modifiers and mouse button.
    var onLink: ((URL, NSEvent.ModifierFlags, Int) -> Void)?
    /// The pointer moved over the article (the window's link status bubble).
    var onHover: ((WKWebView, AnyObject?, UInt) -> Void)?
    /// Test aid (--reader-test): the reader page finished loading.
    var onLoadForTest: (() -> Void)?
    /// The article on screen finished loading, or failed to (find searches it again).
    var onLoad: (() -> Void)?
    /// Find highlights from find.js in this view: current, others, viewport width, generation.
    var onFindRects: (([FindGeometry.Rect], [FindGeometry.Rect], Double, Int) -> Void)?
    /// The HTML in `shownHTML` is loaded (find can search it).
    private(set) var isLoaded = false
    private var articleLoad: WKNavigation?

    override init(frame: NSRect) {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        // Find in Reader: the same find.js and handler as on a page, in this
        // view's find world only (the reader page itself runs no script).
        let handler = ReaderFindHandler()
        config.userContentController.add(handler, contentWorld: Tab.findWorld, name: "zsFind")
        webView = WKWebView(frame: .zero, configuration: config)
        super.init(frame: frame)
        handler.reader = self
        webView.navigationDelegate = self
        // For the hover SPI below only; nothing else of WKUIDelegate is answered.
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = false
        webView.allowsLinkPreview = false
        webView.setAccessibilityLabel("Reader")
        webView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(webView)
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: topAnchor),
            webView.bottomAnchor.constraint(equalTo: bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func show(_ html: String) {
        guard html != shownHTML else { return }
        shownHTML = html
        isLoaded = false
        if !rulesAttached {
            rulesAttached = true
            ContentBlocker.shared.attach(to: webView.configuration.userContentController) { [weak self] in
                guard let self else { return }
                self.rulesReady = true
                if let h = self.shownHTML { self.articleLoad = self.webView.loadHTMLString(h, baseURL: nil) }
            }
            return
        }
        if rulesReady { articleLoad = webView.loadHTMLString(html, baseURL: nil) }
    }

    /// The same article in another appearance: two attributes on the
    /// loaded page's root (from the find world; the page runs no script).
    /// The block at the top of the view stays where it was (a new font
    /// reflows the text), and find's highlights follow the text, with the
    /// current match unchanged. An article still loading is loaded again in
    /// the new appearance.
    func restyle(_ html: String, _ appearance: ReaderAppearance) {
        guard shownHTML != nil, html != shownHTML else { return }
        shownHTML = html
        guard isLoaded else {
            if rulesReady { articleLoad = webView.loadHTMLString(html, baseURL: nil) }
            return
        }
        webView.callAsyncJavaScript(Self.restyleJS, arguments: ["t": appearance.theme.rawValue, "f": appearance.font.rawValue],
                                    in: nil, in: Tab.findWorld) { _ in }
    }

    static let restyleJS = """
    const root = document.documentElement;
    let anchor = null, top = 0;
    if (window.scrollY > 0) {
      for (const b of document.querySelectorAll('article p, article h2, article h3, article h4, article h5, article h6, article li, article pre, article figure, article header')) {
        const r = b.getBoundingClientRect();
        if (r.height > 0 && r.bottom > 0) { anchor = b; top = r.top; break; }
      }
    }
    root.dataset.theme = t;
    root.dataset.font = f;
    if (anchor) window.scrollBy(0, anchor.getBoundingClientRect().top - top);
    if (globalThis.zsFind) zsFind.report();
    return true;
    """

    /// Drops the page (memory) when no tab of the window is in Reader.
    func clear() {
        shownHTML = nil
        isLoaded = false
        articleLoad = nil
        if rulesReady { webView.loadHTMLString("", baseURL: nil) }
    }

    /// Runs `call` in this view's find world (see Tab.findCall). Nothing
    /// until the article is loaded: `onLoad` searches again then.
    func findCall(_ call: String, _ args: [String: Any] = [:], completion: @escaping (Any?) -> Void) {
        guard isLoaded, shownHTML != nil, !Tab.findJS.isEmpty else { completion(nil); return }
        webView.callAsyncJavaScript(Tab.findJS + "\n" + call, arguments: args, in: nil, in: Tab.findWorld) { result in
            completion(try? result.get())
        }
    }

    /// WebKit SPI (WKUIDelegatePrivate), as on a page: where a link goes.
    @objc(_webView:mouseDidMoveOverElement:withFlags:userInfo:)
    func readerHover(_ webView: WKWebView, element: AnyObject?, flags: UInt, userInfo: AnyObject?) {
        onHover?(webView, element, flags)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let url = navigationAction.request.url
        if navigationAction.navigationType == .linkActivated, let url,
           ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
            decisionHandler(.cancel)
            onLink?(url, navigationAction.modifierFlags, navigationAction.buttonNumber)
            return
        }
        // Only our own HTML (loadHTMLString commits as about:blank).
        let ours = navigationAction.navigationType == .other && navigationAction.targetFrame?.isMainFrame == true
            && url?.absoluteString == "about:blank"
        decisionHandler(ours ? .allow : .cancel)
    }

    /// An article is on its way (rules compiling or the HTML loading): find
    /// waits for it. After a failed load nothing is coming, and find answers
    /// "No results" rather than waiting forever.
    var isWaitingForLoad: Bool {
        shownHTML != nil && !isLoaded && (articleLoad != nil || !rulesReady)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // Only the article on screen now (not a late answer for an older
        // one, nor the empty page of clear()).
        if navigation != nil, navigation === articleLoad, shownHTML != nil {
            isLoaded = true
            onLoad?()
        }
        onLoadForTest?()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        loadFailed(navigation)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        loadFailed(navigation)
    }

    private func loadFailed(_ navigation: WKNavigation?) {
        guard navigation != nil, navigation === articleLoad else { return }
        articleLoad = nil
        isLoaded = false
        onLoad?() // find stops waiting
    }

    /// The reader's own web process died: load the article again (a find
    /// in flight waits for it).
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        isLoaded = false
        articleLoad = nil
        if rulesReady, let h = shownHTML { articleLoad = webView.loadHTMLString(h, baseURL: nil) }
        if articleLoad == nil { onLoad?() }
    }
}

/// Find rectangles from the Reader view's find world (the reader page has no
/// scripts of its own, and the handler exists in that world only).
final class ReaderFindHandler: NSObject, WKScriptMessageHandler {
    weak var reader: ReaderView?

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let reader, message.webView === reader.webView, reader.isLoaded,
              let body = message.body as? [String: Any] else { return }
        let width = (body["viewportWidth"] as? NSNumber)?.doubleValue ?? 0
        let generation = (body["generation"] as? NSNumber)?.intValue ?? -1
        reader.onFindRects?(FindGeometry.parse(body["current"], limit: 64), FindGeometry.parse(body["others"]), width, generation)
    }
}

extension BrowserWindowController {
    var readerView: ReaderView {
        if let v = readerViewStorage { return v }
        let v = ReaderView()
        v.translatesAutoresizingMaskIntoConstraints = false
        v.onLink = { [weak self] url, flags, button in self?.openReaderLink(url, modifiers: flags, button: button) }
        v.onLoad = { [weak self] in self?.readerFindLoaded() }
        v.onHover = { [weak self] wv, element, flags in self?.pageHover(wv, element: element, flags: flags, userInfo: nil) }
        v.onFindRects = { [weak self, weak v] current, others, width, generation in
            guard let self, let v, self.findsInReader else { return }
            self.showFindRects(current, others, viewportWidth: width, generation: generation, in: v.webView)
        }
        readerViewStorage = v
        return v
    }

    var isReaderShown: Bool { current?.readerHTML != nil }

    /// Reader is offered on a web page that read like an article when it loaded.
    func canShowReader(_ tab: Tab) -> Bool {
        guard !tab.showsStartPage, tab.crashNotice == nil, let url = tab.committedURL,
              ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return false }
        return tab.readerAvailable
    }

    /// ⇧⌘R, View ▸ Show/Hide Reader, or the button in the address bar.
    @objc func toggleReader(_ sender: Any?) {
        guard let tab = current else { return }
        if tab.readerHTML != nil { closeReader(in: tab); return }
        guard canShowReader(tab), let js = PageScripts.source("reader") else { NSSound.beep(); return }
        let page = tab.committedURL
        let commits = tab.readerCommits
        let started = ProcessInfo.processInfo.systemUptime
        tab.webView.evaluateJavaScript(js, in: nil, in: Tab.agentWorld) { [weak self, weak tab] result in
            // The same page still (a reload commits the same address: the counter tells).
            guard let self, let tab, tab.committedURL == page, tab.readerCommits == commits,
                  self.tabs.contains(where: { $0 === tab }) else { return }
            let ms = (ProcessInfo.processInfo.systemUptime - started) * 1000
            var input: ReaderInput?
            switch result {
            case .success(let value):
                let json = value as? String ?? ""
                // A page that sends more than an article's worth is refused, not decoded on the main thread.
                if json.utf8.count <= ReaderExtractor.maximumInputBytes {
                    do { input = try JSONDecoder().decode(ReaderInput.self, from: Data(json.utf8)) }
                    catch { if self.readerOpenedForTest != nil { print("reader: input not read: \(error)") } }
                }
            case .failure(let error):
                if self.readerOpenedForTest != nil { print("reader: script failed: \(error)") }
            }
            // The text was read at input.url (location.href): a single-page app
            // that already pushed its next address but not its next article
            // doesn't get the old article under the new address.
            guard let input, let readAt = URL(string: input.url),
                  ReaderExtractor.stillShows(opened: readAt, now: tab.liveWebView?.url),
                  let article = ReaderExtractor.article(from: input) else {
                NSSound.beep()
                self.readerOpenedForTest?(nil, input.map { ($0, ms) })
                return
            }
            tab.readerHTML = ReaderHTML.render(article, appearance: Self.readerAppearance)
            tab.readerURL = readAt
            self.readerOpenedForTest?(article, (input, ms))
            if tab === self.current {
                self.syncReader()
                self.window?.makeFirstResponder(self.readerView.webView)
            }
        }
    }

    func closeReader(in tab: Tab) {
        guard tab.readerHTML != nil else { return }
        tab.readerHTML = nil
        tab.readerURL = nil
        guard tab === current else { return }
        // Focus goes back to the page only from Reader (not from the address bar
        // the user is typing in when a page's own address change closes it).
        let hadFocus = readerViewStorage.map { window?.firstResponder === $0.webView } ?? false
        syncReader()
        if hadFocus, let wv = tab.liveWebView { window?.makeFirstResponder(wv) }
    }

    /// Puts the reader over the current tab's page, or takes it away.
    func syncReader() {
        // Find with its bar open follows what's on screen: the article or the page.
        // (On screen is what counts: closeReader has already cleared readerHTML.)
        let searchedReader = readerViewStorage?.superview != nil
        defer {
            syncReaderButton()
            findTargetMayHaveChanged(wasReader: searchedReader)
        }
        readerViewStorage?.removeFromSuperview()
        hideLinkStatus() // it named a link of what was on screen
        // A crashed or stopped page gets its panel, not the old article over it.
        if let tab = current, tab.crashNotice != nil { tab.readerHTML = nil }
        guard let tab = current, let html = tab.readerHTML, let wv = tab.liveWebView else {
            if let v = readerViewStorage, !tabs.contains(where: { $0.readerHTML != nil }) { v.clear() }
            return
        }
        let rv = readerView
        // Over the page only: the lookalike and other bars above it stay visible.
        webContainer.addSubview(rv, positioned: .above, relativeTo: wv)
        NSLayoutConstraint.activate([
            rv.topAnchor.constraint(equalTo: wv.topAnchor),
            rv.bottomAnchor.constraint(equalTo: wv.bottomAnchor),
            rv.leadingAnchor.constraint(equalTo: wv.leadingAnchor),
            rv.trailingAnchor.constraint(equalTo: wv.trailingAnchor),
        ])
        rv.webView.pageZoom = tab.readerZoom
        // A tab in the background kept the appearance it was opened with.
        let styled = ReaderHTML.restyled(html, Self.readerAppearance)
        tab.readerHTML = styled
        rv.show(styled)
    }

    func syncReaderButton() {
        let open = current?.readerHTML != nil
        readerButton.isHidden = !(open || (current.map(canShowReader) ?? false))
        readerButton.image = NSImage(systemSymbolName: open ? "doc.plaintext.fill" : "doc.plaintext",
                                     accessibilityDescription: open ? "Hide Reader" : "Show Reader")
        readerButton.contentTintColor = open ? .controlAccentColor : nil
        readerButton.toolTip = open ? "Hide Reader (⇧⌘R)" : "Show Reader (⇧⌘R)"
        readerStyleButton.isHidden = !open
    }

    /// After each load: does the page read like an article? (button only).
    func probeReader(_ tab: Tab, webView: WKWebView) {
        guard !tab.showsStartPage, let url = webView.url, ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return }
        let page = tab.committedURL
        webView.evaluateJavaScript(PageScripts.readerProbe, in: nil, in: Tab.agentWorld) { [weak self, weak tab] result in
            guard let self, let tab, tab.committedURL == page else { return }
            if case .success(let v) = result { tab.readerAvailable = (v as? Bool) == true }
            if tab === self.current { self.syncReaderButton() }
        }
    }

    /// A new page in the tab: Reader closes, the button waits for the next probe.
    func readerPageCommitted(_ tab: Tab) {
        tab.readerCommits &+= 1
        tab.readerAvailable = false
        if tab.readerHTML != nil { closeReader(in: tab) }
        if tab === current { syncReaderButton() }
    }

    /// The tab's address changed: a site's own pushState to another article
    /// closes Reader (an in-page #fragment jump doesn't).
    func readerAddressChanged(_ tab: Tab) {
        guard tab.readerHTML != nil, let wv = tab.liveWebView, !wv.isLoading,
              !ReaderExtractor.stillShows(opened: tab.readerURL, now: wv.url) else { return }
        closeReader(in: tab)
    }

    // MARK: Reader appearance

    static var readerAppearance: ReaderAppearance { BrowserSettings.readerAppearance(in: AppSettings.defaults) }

    /// The theme and font items, for the "Aa" button and View ▸ Reader Appearance.
    static func readerAppearanceItems() -> [NSMenuItem] {
        var items: [NSMenuItem] = []
        for t in ReaderAppearance.Theme.allCases {
            let i = NSMenuItem(title: t.title, action: #selector(chooseReaderAppearance(_:)), keyEquivalent: "")
            i.representedObject = "theme:" + t.rawValue
            items.append(i)
        }
        items.append(.separator())
        for f in ReaderAppearance.Font.allCases {
            let i = NSMenuItem(title: f.title, action: #selector(chooseReaderAppearance(_:)), keyEquivalent: "")
            i.representedObject = "font:" + f.rawValue
            items.append(i)
        }
        return items
    }

    /// The "Aa" button next to the Reader button: the menu under it.
    @objc func showReaderAppearanceMenu(_ sender: NSButton) {
        let menu = NSMenu(title: "Reader Appearance")
        for i in Self.readerAppearanceItems() {
            i.target = self
            menu.addItem(i)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    /// The item's state (a checkmark on the current theme and font); only while Reader is up.
    func validateReaderAppearance(_ item: NSMenuItem) -> Bool {
        guard let tag = item.representedObject as? String else { return false }
        let a = Self.readerAppearance
        item.state = tag == "theme:" + a.theme.rawValue || tag == "font:" + a.font.rawValue ? .on : .off
        return isReaderShown
    }

    /// A theme or font: kept as the setting, applied at once to the
    /// article on screen in every window (a tab in the background gets it
    /// when it is shown).
    @objc func chooseReaderAppearance(_ sender: Any?) {
        guard let tag = (sender as? NSMenuItem)?.representedObject as? String else { return }
        var a = Self.readerAppearance
        let parts = tag.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return }
        if parts[0] == "theme", let t = ReaderAppearance.Theme(rawValue: parts[1]) { a.theme = t }
        else if parts[0] == "font", let f = ReaderAppearance.Font(rawValue: parts[1]) { a.font = f }
        else { return }
        BrowserSettings.setReaderAppearance(a, in: AppSettings.defaults)
        var controllers = (NSApp.delegate as? AppDelegate)?.windows ?? []
        if !controllers.contains(where: { $0 === self }) { controllers.append(self) }
        for wc in controllers { wc.readerAppearanceChanged(a) }
    }

    func readerAppearanceChanged(_ a: ReaderAppearance) {
        guard let tab = current, let html = tab.readerHTML, let rv = readerViewStorage, rv.superview != nil else { return }
        let styled = ReaderHTML.restyled(html, a)
        tab.readerHTML = styled
        rv.restyle(styled, a)
    }

    /// ⌘+ / ⌘− / ⌘0 while Reader is up: its text size, not the site's zoom.
    func zoomReader(_ key: ZoomKey) -> Bool {
        guard let tab = current, tab.readerHTML != nil, let rv = readerViewStorage else { return false }
        switch key {
        case .zoomIn: tab.readerZoom = SiteZoom.step(from: tab.readerZoom, by: 1)
        case .zoomOut: tab.readerZoom = SiteZoom.step(from: tab.readerZoom, by: -1)
        case .actualSize: tab.readerZoom = 1
        }
        rv.webView.pageZoom = tab.readerZoom
        return true
    }

    /// A link in Reader. A click goes to it in this tab as the page's own
    /// navigation (from the page, in the isolated world: the cookies of a
    /// click on that link, not a browser-started load). ⌘-click or middle
    /// click: a new tab, the same way as ⌘-click on the page.
    func openReaderLink(_ url: URL, modifiers: NSEvent.ModifierFlags, button: Int) {
        guard let tab = current, tab.readerHTML != nil, let wv = tab.liveWebView else { return }
        // A pinned tab's rule is for a plain click, as on the page (⌥ counts
        // as plain here: Reader has no ⌥-click download), so the link
        // bubble says what happens.
        let plain = modifiers.isDisjoint(with: [.command, .shift, .control]) && button <= 1
        let pinnedElsewhere = TabPinning.linkOpensNewTab(isPinned: tab.isPinned && plain, userClick: true, method: "GET",
                                                         fromMainFrame: true, current: tab.committedURL, target: url)
        if modifiers.contains(.command) || button == 4 || pinnedElsewhere {
            PopupGate.userOpenedLink(now: ProcessInfo.processInfo.systemUptime, burst: &popupBurst)
            let foreground = pinnedElsewhere && !modifiers.contains(.command) && button != 4
                || modifiers.contains(.shift) != Self.switchesToNewTabs
            reaskAsNewTab(url, foreground: foreground, noReferrer: true, in: tab, webView: wv) { NSSound.beep() }
            return
        }
        closeReader(in: tab)
        tab.nextNavigationCountable = true // the user's click: it goes in History
        wv.callAsyncJavaScript("location.assign(u)", arguments: ["u": url.absoluteString], in: nil, in: Tab.agentWorld) { result in
            if case .failure = result { NSSound.beep() }
        }
    }
}
