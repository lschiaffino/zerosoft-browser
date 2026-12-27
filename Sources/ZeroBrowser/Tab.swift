import WebKit

/// One tab = one WKWebView. WebKit runs its content in a separate
/// WebContent process; the agent reads it from an isolated content world.
final class Tab: NSObject {
    static let agentWorld = WKContentWorld.world(name: "zerosoft-agent")

    let webView: WKWebView
    var onChange: (() -> Void)?

    private var observations: [NSKeyValueObservation] = []

    init(dataStore: WKWebsiteDataStore) {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = dataStore
        config.preferences.isFraudulentWebsiteWarningEnabled = true
        config.defaultWebpagePreferences.preferredContentMode = .desktop
        config.upgradeKnownHostsToHTTPS = true
        webView = WKWebView(frame: .zero, configuration: config)
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsMagnification = true
        super.init()
        observations = [
            webView.observe(\.title) { [weak self] _, _ in DispatchQueue.main.async { self?.onChange?() } },
            webView.observe(\.url) { [weak self] _, _ in DispatchQueue.main.async { self?.onChange?() } },
            webView.observe(\.isLoading) { [weak self] _, _ in DispatchQueue.main.async { self?.onChange?() } },
        ]
    }

    var displayTitle: String {
        if let t = webView.title, !t.isEmpty { return t }
        if let h = webView.url?.host { return h }
        return "New Tab"
    }

    func load(_ url: URL?) {
        ContentBlocker.shared.attach(to: webView.configuration.userContentController) { [weak self] in
            guard let self else { return }
            if let url { self.webView.load(URLRequest(url: url)) }
            else { self.webView.loadHTMLString(StartPage.html(rules: ContentBlocker.shared.ruleCount), baseURL: nil) }
        }
    }

    /// Loads local HTML (benchmark pages) once the blocker rules are attached.
    func load(html: String) {
        ContentBlocker.shared.attach(to: webView.configuration.userContentController) { [weak self] in
            self?.webView.loadHTMLString(html, baseURL: nil)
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
