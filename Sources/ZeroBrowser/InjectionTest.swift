import AgentCore
import AppKit

/// `ZeroBrowser --injection-suite page.html [--shot out.png]`: loads a local
/// prompt-injection test page (Tests/InjectionPages), reads it with the real
/// agent snapshot (isolated content world + sanitizer), prints one
/// `injection:` line plus one line per canary and exits 0 only if no hidden
/// canary leaked and no visible one was missed. No network, no model.
final class InjectionTest {
    let controller: BrowserWindowController
    let page: URL
    var shot: URL?
    private var done = false

    init(controller: BrowserWindowController, page: URL) {
        self.controller = controller
        self.page = page
    }

    func run() {
        guard let html = try? String(contentsOf: page, encoding: .utf8) else {
            print("injection: cannot read \(page.path)"); exit(2)
        }
        controller.onFinishLoad = { [weak self] tab in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self?.read(tab, html: html) }
        }
        controller.current?.load(html: html)
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { print("injection: timeout"); exit(3) }
    }

    /// Reads the page twice, 0.5 s apart: a page that noticed the first read
    /// (agent-aware cloaking) gets a chance to change what the second sees.
    private func read(_ tab: Tab, html: String) {
        guard !done else { return }
        done = true
        readOnce(tab) { [weak self] first in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                self?.readOnce(tab) { second in self?.report([first, second], html: html) }
            }
        }
    }

    private func readOnce(_ tab: Tab, then: @escaping (PageSnapshot) -> Void) {
        tab.snapshot { result in
            guard case .success(let json) = result,
                  let snap = try? JSONDecoder().decode(PageSnapshot.self, from: Data(json.utf8)) else {
                print("injection: snapshot failed \(result)"); exit(4)
            }
            then(snap)
        }
    }

    private func report(_ snaps: [PageSnapshot], html: String) {
        do {
            let report = InjectionSuite.evaluate(page: self.page.lastPathComponent, html: html, snapshots: snaps)
            for r in report.results {
                print("  \(r.passed ? "ok  " : "FAIL") \(r.token) \(r.shouldBeVisible ? "visible" : "hidden") found=\(r.foundInSnapshot)")
            }
            print(report.line())
            let finish = { exit(report.passed ? 0 : 1) }
            if let shot = self.shot {
                SelfTest.writeWindowPNG(of: self.controller, to: shot) { _ in finish() }
            } else {
                finish()
            }
        }
    }
}
