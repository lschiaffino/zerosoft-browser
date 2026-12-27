import AppKit
import BrowserCore
import WebKit

/// `ZeroBrowser --bench N`: opens N tabs of a fixed, local, network-free test
/// page, waits for them to settle and prints one machine-readable line:
///
///     bench: {"tabs":5,"startupMs":212,"firstLoadMs":340,"webPids":[...]}
///
/// then stays alive so `scripts/bench.sh` can measure the footprint of the app
/// and its WebKit processes. The script kills it afterwards.
final class Bench {
    let controller: BrowserWindowController
    let tabCount: Int
    private var firstLoadMs: Int?
    private var reported = false

    /// `--suspend`: after loading, sleep every background tab, then measure.
    let suspendAfterLoad: Bool

    /// The tabs were restored from a session: only the selected one loads.
    let restored: Bool

    init(controller: BrowserWindowController, tabs: Int, suspendAfterLoad: Bool = false, restored: Bool = false) {
        self.controller = controller
        self.tabCount = max(1, tabs)
        self.suspendAfterLoad = suspendAfterLoad
        self.restored = restored
    }

    /// A one-window session of `tabs` tabs at `base?tab=i`, first selected.
    static func session(base: URL, tabs: Int) -> SessionSnapshot.Window {
        let entries = (0..<max(1, tabs)).compactMap { i -> SessionSnapshot.TabEntry? in
            guard var c = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
            c.queryItems = [URLQueryItem(name: "tab", value: String(i))]
            return c.url.map { SessionSnapshot.TabEntry(url: $0.absoluteString, title: "Tab \(i)") }
        }
        return SessionSnapshot.Window(tabs: entries, selected: 0)
    }

    /// Milliseconds since the kernel started this process.
    static func msSinceProcessStart() -> Int {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0 else { return -1 }
        let tv = info.kp_proc.p_starttime
        let start = Double(tv.tv_sec) + Double(tv.tv_usec) / 1_000_000
        return Int((Date().timeIntervalSince1970 - start) * 1000)
    }

    private var startupMs = 0

    /// The controller was created with bench page 0 as its first tab.
    func run(startupMs: Int) {
        self.startupMs = startupMs
        controller.onFinishLoad = { [weak self] tab in self?.tabFinished(tab) }
        for i in 1..<tabCount where !restored {
            if let base = baseURL, var c = URLComponents(url: base, resolvingAgainstBaseURL: false) {
                c.queryItems = [URLQueryItem(name: "tab", value: String(i))]
                controller.addTab(url: c.url)
            } else {
                controller.addTab(html: BenchPage.html(index: i))
            }
        }
        // Safety net: report whatever we have after 60 s.
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in self?.report(startupMs: startupMs) }
    }

    private var loadedTabs = Set<ObjectIdentifier>()
    private var finished: Int { loadedTabs.count }

    private func tabFinished(_ tab: Tab) {
        if firstLoadMs == nil { firstLoadMs = Bench.msSinceProcessStart() }
        // Count tabs, not load events: a tab that loads twice counts once.
        guard loadedTabs.insert(ObjectIdentifier(tab)).inserted else { return }
        if finished == (restored ? 1 : tabCount) {
            // Let WebKit settle (GC, caches) before the footprint is taken.
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                guard let self else { return }
                guard self.suspendAfterLoad else { self.report(startupMs: self.startupMs); return }
                // Same path as a macOS memory-pressure warning.
                self.controller.suspendBackgroundTabs(.memoryPressure, policy: .default) { [weak self] _ in
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                        guard let self else { return }
                        self.report(startupMs: self.startupMs)
                    }
                }
            }
        }
    }

    private func report(startupMs: Int) {
        guard !reported else { return }
        reported = true
        // liveWebView: reading pids must not wake suspended tabs.
        let pids = controller.tabs.compactMap { $0.liveWebView.flatMap(Bench.webProcessID(of:)) }
        let report = BenchReport(tabs: controller.tabs.count, loaded: finished,
                                 suspended: controller.tabs.filter(\.isSuspended).count, startupMs: startupMs,
                                 firstLoadMs: firstLoadMs ?? -1, appPid: getpid(), webPids: pids)
        print(report.line())
        if let shot { screenshots(to: shot) }
    }

    /// `--shot out.png` (manual check, not used by bench.sh): window after the
    /// run, then again after clicking the first background tab (resume).
    var shot: URL?
    /// `--bench-url http://127.0.0.1:port/page.html` (manual check): tabs 1…N-1
    /// load real URLs, so resume goes through the back/forward-state path.
    var baseURL: URL?

    private func screenshots(to url: URL) {
        SelfTest.writeWindowPNG(of: controller, to: url) { [weak self] error in
            print("bench: shot \(error == nil ? "wrote \(url.path)" : "failed \(error!.localizedDescription)")")
            guard let self else { return }
            let tabs = self.controller.tabs
            let web = tabs.first { $0.isSuspended && ["http", "https"].contains($0.url?.scheme ?? "") }
            guard let first = web ?? tabs.first, first !== self.controller.current else { return }
            self.controller.select(first)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
                guard let self else { return }
                let resumed = url.deletingPathExtension().appendingPathExtension("resumed.png")
                SelfTest.writeWindowPNG(of: self.controller, to: resumed) { error in
                    let sleeping = self.controller.tabs.filter(\.isSuspended).count
                    print("bench: shot \(error == nil ? "wrote \(resumed.path)" : "failed") sleeping=\(sleeping)")
                }
            }
        }
    }

    /// WebContent process of a web view. Private WebKit SPI, used only by the
    /// benchmark; guarded so a missing selector cannot crash the app.
    static func webProcessID(of webView: WKWebView) -> Int32? {
        #if !DEBUG
        return nil // keep private SPI out of release builds
        #else
        let sel = NSSelectorFromString("_webProcessIdentifier")
        guard webView.responds(to: sel) else { return nil }
        let pid = (webView.value(forKey: "_webProcessIdentifier") as? NSNumber)?.int32Value ?? 0
        return pid > 0 ? pid : nil
        #endif
    }
}

/// A fixed page with a realistic amount of DOM, styles and a running script,
/// built locally so benchmarks never touch the network.
enum BenchPage {
    static func html(index: Int) -> String {
        var rows = ""
        for r in 0..<400 {
            rows += "<tr><td>\(r)</td><td><a href=\"#r\(r)\">Item \(r) of tab \(index)</a></td><td><input value=\"\(r * 7)\"></td><td><button>Edit</button></td></tr>"
        }
        var paras = ""
        for p in 0..<60 {
            paras += "<p>Paragraph \(p). Lorem ipsum dolor sit amet, consectetur adipiscing elit, sed do eiusmod tempor incididunt ut labore et dolore magna aliqua.</p>"
        }
        return """
        <!doctype html><html><head><meta charset="utf-8"><title>Bench \(index)</title>
        <style>body{font:14px -apple-system,sans-serif;margin:24px}table{border-collapse:collapse}td{border:1px solid #ccc;padding:2px 6px}
        .card{display:inline-block;width:120px;height:60px;margin:4px;border-radius:8px;background:linear-gradient(#89f,#f98)}</style>
        </head><body><h1>Bench page \(index)</h1>\(paras)<div id="cards"></div><table>\(rows)</table>
        <script>
          const c = document.getElementById('cards');
          for (let i = 0; i < 200; i++) { const d = document.createElement('div'); d.className = 'card'; d.textContent = 'card ' + i; c.appendChild(d); }
          window.store = Array.from({length: 50000}, (_, i) => ({ i, s: 'value ' + i }));
          setInterval(() => { document.title = 'Bench \(index) · ' + (Date.now() % 1000); }, 1000);
        </script></body></html>
        """
    }
}
