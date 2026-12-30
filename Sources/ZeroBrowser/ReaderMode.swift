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
final class ReaderView: NSView, WKNavigationDelegate {
    let webView: WKWebView
    private(set) var shownHTML: String?
    private var rulesAttached = false
    private var rulesReady = false
    /// A link the user clicked, with the click's modifiers and mouse button.
    var onLink: ((URL, NSEvent.ModifierFlags, Int) -> Void)?
    /// Test aid (--reader-test): the reader page finished loading.
    var onLoadForTest: (() -> Void)?

    override init(frame: NSRect) {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        webView = WKWebView(frame: .zero, configuration: config)
        super.init(frame: frame)
        webView.navigationDelegate = self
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
        if !rulesAttached {
            rulesAttached = true
            ContentBlocker.shared.attach(to: webView.configuration.userContentController) { [weak self] in
                guard let self else { return }
                self.rulesReady = true
                if let h = self.shownHTML { self.webView.loadHTMLString(h, baseURL: nil) }
            }
            return
        }
        if rulesReady { webView.loadHTMLString(html, baseURL: nil) }
    }

    /// Drops the page (memory) when no tab of the window is in Reader.
    func clear() {
        shownHTML = nil
        if rulesReady { webView.loadHTMLString("", baseURL: nil) }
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

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { onLoadForTest?() }
}

extension BrowserWindowController {
    var readerView: ReaderView {
        if let v = readerViewStorage { return v }
        let v = ReaderView()
        v.translatesAutoresizingMaskIntoConstraints = false
        v.onLink = { [weak self] url, flags, button in self?.openReaderLink(url, modifiers: flags, button: button) }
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
            tab.readerHTML = ReaderHTML.render(article)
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
        defer { syncReaderButton() }
        readerViewStorage?.removeFromSuperview()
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
        rv.show(html)
    }

    func syncReaderButton() {
        let open = current?.readerHTML != nil
        readerButton.isHidden = !(open || (current.map(canShowReader) ?? false))
        readerButton.image = NSImage(systemSymbolName: open ? "doc.plaintext.fill" : "doc.plaintext",
                                     accessibilityDescription: open ? "Hide Reader" : "Show Reader")
        readerButton.contentTintColor = open ? .controlAccentColor : nil
        readerButton.toolTip = open ? "Hide Reader (⇧⌘R)" : "Show Reader (⇧⌘R)"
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
        let pinnedElsewhere = TabPinning.linkOpensNewTab(isPinned: tab.isPinned, userClick: true, method: "GET", fromMainFrame: true,
                                                         current: tab.committedURL, target: url)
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
