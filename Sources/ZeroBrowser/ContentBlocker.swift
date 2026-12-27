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

    func prepare() {
        guard let url = Bundle.module.url(forResource: "blocklist", withExtension: "json"),
              let json = try? String(contentsOf: url, encoding: .utf8) else {
            lastError = "blocklist.json missing"; return
        }
        ruleCount = (try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [Any])?.count ?? 0
        WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "zerosoft-starter-v1", encodedContentRuleList: json) { [weak self] list, error in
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
