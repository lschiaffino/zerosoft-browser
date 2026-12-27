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
    /// Called for every web view this tab creates (first one and after a resume).
    private let configure: (WKWebView) -> Void
    private let dataStore: WKWebsiteDataStore

    /// The live web view, or nil while suspended. Use this from code that must
    /// not wake the tab up (tab strip, delegate lookups, benchmarks).
    private(set) var liveWebView: WKWebView?
    private(set) var lastActive = Date()
    private var observations: [NSKeyValueObservation] = []

    // Kept while suspended.
    private var savedState: Any?
    private var savedURL: URL?
    private var savedTitle: String?

    init(dataStore: WKWebsiteDataStore, configure: @escaping (WKWebView) -> Void) {
        self.dataStore = dataStore
        self.configure = configure
        super.init()
        liveWebView = makeWebView()
    }

    private func makeWebView() -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = dataStore
        config.preferences.isFraudulentWebsiteWarningEnabled = true
        config.defaultWebpagePreferences.preferredContentMode = .desktop
        config.upgradeKnownHostsToHTTPS = true
        let wv = WKWebView(frame: .zero, configuration: config)
        wv.allowsBackForwardNavigationGestures = true
        wv.allowsMagnification = true
        observations = [
            wv.observe(\.title) { [weak self] _, _ in DispatchQueue.main.async { self?.onChange?() } },
            wv.observe(\.url) { [weak self] _, _ in DispatchQueue.main.async { self?.onChange?() } },
            wv.observe(\.isLoading) { [weak self] _, _ in DispatchQueue.main.async { self?.onChange?() } },
        ]
        configure(wv)
        return wv
    }

    /// The web view, resuming the tab first if it is suspended.
    var webView: WKWebView {
        if let liveWebView { return liveWebView }
        return resume()
    }

    var isSuspended: Bool { liveWebView == nil }
    var url: URL? { liveWebView?.url ?? savedURL }

    var displayTitle: String {
        let title = liveWebView?.title ?? savedTitle
        if let t = title, !t.isEmpty { return t }
        if let h = url?.host { return h }
        return "New Tab"
    }

    func markActive() { lastActive = Date() }

    /// Snapshot for `SuspensionPolicy`. Camera/mic capture counts as media.
    func activity(id: Int, isCurrent: Bool) -> TabActivity {
        let wv = liveWebView
        let capturing = wv.map { $0.cameraCaptureState != .none || $0.microphoneCaptureState != .none } ?? false
        return TabActivity(id: id, isCurrent: isCurrent, isSuspended: wv == nil,
                           isLoading: wv?.isLoading ?? false, isPlayingMedia: capturing,
                           lastActive: lastActive)
    }

    /// Tears the web view down, keeping URL, title and back/forward state.
    /// Skips tabs that are playing media (checked asynchronously with WebKit).
    func suspend(completion: ((Bool) -> Void)? = nil) {
        guard let wv = liveWebView else { completion?(false); return }
        wv.requestMediaPlaybackState { [weak self] state in
            guard let self, self.liveWebView === wv, state != .playing, !wv.isLoading else { completion?(false); return }
            self.savedURL = wv.url
            self.savedTitle = wv.title
            self.savedState = wv.interactionState
            self.observations = []
            wv.stopLoading()
            wv.navigationDelegate = nil
            wv.uiDelegate = nil
            wv.removeFromSuperview()
            self.liveWebView = nil
            self.onChange?()
            completion?(true)
        }
    }

    @discardableResult
    private func resume() -> WKWebView {
        let wv = makeWebView()
        liveWebView = wv
        let state = savedState, url = savedURL
        savedState = nil; savedURL = nil; savedTitle = nil
        // Local HTML (start page) has no URL to come back to: show the start page.
        let isWebPage = url.map { ["http", "https"].contains($0.scheme?.lowercased() ?? "") } ?? false
        ContentBlocker.shared.attach(to: wv.configuration.userContentController) { [weak self, weak wv] in
            guard let self, let wv, self.liveWebView === wv else { return }
            if isWebPage, let state { wv.interactionState = state }
            else if isWebPage, let url { wv.load(URLRequest(url: url)) }
            else { wv.loadHTMLString(StartPage.html(rules: ContentBlocker.shared.ruleCount), baseURL: nil) }
        }
        return wv
    }

    func load(_ url: URL?) {
        let wv = webView
        ContentBlocker.shared.attach(to: wv.configuration.userContentController) {
            if let url { wv.load(URLRequest(url: url)) }
            else { wv.loadHTMLString(StartPage.html(rules: ContentBlocker.shared.ruleCount), baseURL: nil) }
        }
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
        guard let url = Bundle.module.url(forResource: "snapshot", withExtension: "js"),
              let js = try? String(contentsOf: url, encoding: .utf8) else {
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
