import AppKit
import BrowserCore
import WebKit

/// `ZeroBrowser --tracker-bench out.json sites.txt [--blocking none|starter|all]`
///
/// Loads each site of the list in turn, in a private window (in-memory
/// store: no cookies, history or cache kept, nothing from the user's
/// profile), waits for it to settle and counts the requests the page made
/// and the loads the rules blocked. Requests are collected by a
/// PerformanceObserver installed at document start in an isolated world: the
/// page can't see the list, and clearing or shrinking its own resource
/// timing buffer doesn't hide entries from it. Writes every page and the
/// totals as JSON and prints one summary line; exits non-zero on bad
/// arguments or when the results can't be written.
///
/// `--blocking none` compiles no rules: the stand-in for a browser without
/// built-in blocking (Chrome). `starter` is the hand-written list; `all`
/// (the default) adds the filter lists. Requests stopped by the rules never
/// reach the network, so they don't count as made. Only the top frame's
/// requests are counted, while `blocked` covers every frame (WebKit's count
/// per page): a blocked ad frame hides the requests it would have made, so
/// compare `requests`/`thirdParty` across levels, don't add `blocked` to them.
/// "Third-party" is by site, so a site's own CDN on another domain counts.
///
/// It goes to the public sites in the list over the network: a developer
/// measurement, run by hand, never by the app on its own.
final class TrackerBench {
    enum Level: String { case none, starter, all }

    /// `--blocking X` (default all); nil for an unknown or missing value.
    static func level(_ args: [String]) -> Level? {
        guard let i = args.firstIndex(of: "--blocking") else { return .all }
        return i + 1 < args.count ? Level(rawValue: args[i + 1]) : nil
    }

    let controller: BrowserWindowController
    let sites: [URL]
    let output: URL
    let level: Level
    private var pages: [TrackerReport.Page] = []
    private var index = 0
    private var token = 0
    /// Settle time after the load finished, for late scripts and beacons.
    static let settle: TimeInterval = 5
    static let pageTimeout: TimeInterval = 30

    /// Run at document start in every page of the bench, in an isolated
    /// world: collects the URL of every resource the page loads.
    static let observerSource = """
        window.__zsResources = [];
        new PerformanceObserver(list => { for (const e of list.getEntries()) window.__zsResources.push(e.name); })
          .observe({ type: "resource", buffered: true });
        """
    /// Web views that already have the observer script.
    private var instrumented: Set<ObjectIdentifier> = []

    init(controller: BrowserWindowController, sites: [URL], output: URL, level: Level) {
        self.controller = controller
        self.sites = sites
        self.output = output
        self.level = level
    }

    func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        guard !sites.isEmpty else { print("tracker-bench: FAIL no sites to load"); exit(2) }
        waitForRules(deadline: Date().addingTimeInterval(120))
    }

    private func waitForRules(deadline: Date) {
        guard ContentBlocker.shared.isReady else {
            if Date() > deadline { print("tracker-bench: FAIL the rules never finished compiling"); exit(1) }
            return after(0.2) { [weak self] in self?.waitForRules(deadline: deadline) }
        }
        print("tracker-bench: blocking=\(level.rawValue) rules=\(ContentBlocker.shared.totalRuleCount) sites=\(sites.count)")
        next()
    }

    private func next() {
        guard index < sites.count else { return finish() }
        let url = sites[index]
        token += 1
        let mine = token
        var measured = false
        let measure: () -> Void = { [weak self] in
            guard let self, !measured, mine == self.token else { return }
            measured = true
            self.measure(url)
        }
        // Only a web page's finish counts: a late one from the blank page
        // between sites (no http(s) address) would measure too early.
        controller.onFinishLoad = { [weak self] tab in
            guard let scheme = tab.liveWebView?.url?.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return }
            self?.after(Self.settle, measure)
        }
        if let wv = controller.current?.liveWebView, instrumented.insert(ObjectIdentifier(wv)).inserted {
            wv.configuration.userContentController.addUserScript(
                WKUserScript(source: Self.observerSource, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .defaultClient))
        }
        after(Self.pageTimeout) { [weak self] in
            guard let self, !measured, mine == self.token else { return }
            print("tracker-bench: \(url.host ?? "?") still loading after \(Int(Self.pageTimeout)) s, measured as it is")
            measure()
        }
        controller.open(url, typed: true)
    }

    private func measure(_ url: URL) {
        controller.onFinishLoad = nil
        guard let tab = controller.current, let wv = tab.liveWebView else { return record(nil, url: url) }
        var answered = false
        wv.evaluateJavaScript("window.__zsResources || null", in: nil, in: .defaultClient) { [weak self] result in
            guard let self, !answered else { return }
            answered = true
            // No list: the observer never ran (an error page, a new web view).
            let names = (try? result.get()) as? [String]
            var page = names.map { TrackerReport.page(url: wv.url ?? url, requestURLs: $0, blocked: tab.blockedOnPage) }
            if page?.requests == 0 { page?.loaded = false }
            self.record(page, url: url)
        }
        // A page stuck in a synchronous call never answers.
        after(5) { [weak self] in
            guard let self, !answered else { return }
            answered = true
            self.record(nil, url: url)
        }
    }

    private func record(_ page: TrackerReport.Page?, url: URL) {
        let p = page ?? TrackerReport.Page(url: url.absoluteString, requests: 0, thirdParty: 0, thirdPartySites: 0, blocked: 0, loaded: false)
        pages.append(p)
        print("tracker-bench: \(url.host ?? "?") loaded=\(p.loaded) requests=\(p.requests) thirdParty=\(p.thirdParty) thirdPartySites=\(p.thirdPartySites) blocked=\(p.blocked)")
        index += 1
        // A blank page between sites, so a late request isn't counted twice.
        controller.current?.load(nil)
        after(1) { [weak self] in self?.next() }
    }

    private func finish() {
        let t = TrackerReport.totals(pages)
        let json: [String: Any] = [
            "blocking": level.rawValue, "rules": ContentBlocker.shared.totalRuleCount,
            "totals": ["pages": t.pages, "requests": t.requests, "thirdParty": t.thirdParty,
                       "thirdPartySites": t.thirdPartySites, "blocked": t.blocked],
            "pages": pages.map { ["url": $0.url, "loaded": $0.loaded, "requests": $0.requests, "thirdParty": $0.thirdParty,
                                  "thirdPartySites": $0.thirdPartySites, "blocked": $0.blocked] },
        ]
        do {
            try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys]).write(to: output)
        } catch {
            print("tracker-bench: FAIL couldn't write \(output.path): \(error.localizedDescription)"); exit(1)
        }
        print("tracker-bench: done blocking=\(level.rawValue) pages=\(t.pages)/\(sites.count) requests=\(t.requests) thirdParty=\(t.thirdParty) thirdPartySites=\(t.thirdPartySites) blocked=\(t.blocked)")
        exit(0)
    }

    private func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }
}
