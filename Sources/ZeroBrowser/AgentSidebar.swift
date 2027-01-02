import AppKit
import AgentCore
import BrowserCore

/// Agent panel stub. v0 makes no model calls: it reads a sanitized snapshot
/// of the current tab and runs the mock planner, which shows the policy
/// decisions a real plan would hit. Page content is always shown as DATA.
final class AgentSidebar: NSObject, NSTextFieldDelegate {
    let view = NSView()
    var provider: (() -> Tab?)?

    private let instructionField = NSTextField()
    private let output = NSTextView()
    private let status = NSTextField(labelWithString: "")
    private(set) var lastSnapshot: PageSnapshot?

    override init() {
        super.init()
        build()
    }

    private func build() {
        let title = NSTextField(labelWithString: "Agent")
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        let note = NSTextField(wrappingLabelWithString: "Local mock, no model, nothing leaves this Mac. Only what you type here is an instruction; page text is treated as untrusted data.")
        note.font = .systemFont(ofSize: 11)
        note.textColor = .secondaryLabelColor

        instructionField.placeholderString = "Ask about this tab (e.g. summarize, list links)"
        instructionField.delegate = self
        instructionField.bezelStyle = .roundedBezel

        let run = NSButton(title: "Run", target: self, action: #selector(runInstruction))
        run.bezelStyle = .rounded
        run.keyEquivalent = ""
        let read = NSButton(title: "Read page", target: self, action: #selector(readPage))
        read.bezelStyle = .rounded
        let buttons = NSStackView(views: [read, run])
        buttons.orientation = .horizontal

        status.font = .monospacedSystemFont(ofSize: 10, weight: .regular)
        status.textColor = .secondaryLabelColor

        output.isEditable = false
        output.isRichText = false
        output.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        output.textContainerInset = NSSize(width: 6, height: 6)
        output.isVerticallyResizable = true
        output.autoresizingMask = [.width]
        let scroll = NSScrollView()
        scroll.documentView = output
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder

        let stack = NSStackView(views: [title, note, instructionField, buttons, status, scroll])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        for v in [note, instructionField, scroll] as [NSView] {
            v.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -24).isActive = true
        }
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: view.topAnchor),
            stack.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 200),
        ])
    }

    func focus() { view.window?.makeFirstResponder(instructionField) }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
        runInstruction()
        return true
    }

    @objc func readPage() { run(instruction: nil, completion: nil) }
    @objc func runInstruction() { run(instruction: instructionField.stringValue, completion: nil) }

    /// Which read's answer may be used (AgentReadGate: latest, in time, same tab).
    private(set) var readGate = AgentReadGate()
    /// Test aid: the status line and output text.
    var statusText: String { status.stringValue }
    var outputText: String { output.string }

    /// The completion of the read still waiting (called once, whatever ends it).
    private var waitingCompletion: (() -> Void)?

    private func finishWaiting() {
        let done = waitingCompletion
        waitingCompletion = nil
        done?()
    }

    func run(instruction: String?, completion: (() -> Void)?) {
        // A read this one replaces still tells its caller — after this one
        // is set up, so a caller that starts another read from it can't lose ours.
        let replaced = waitingCompletion
        waitingCompletion = nil
        defer { replaced?() }
        guard let tab = provider?() else { completion?(); return }
        let read = readGate.begin()
        waitingCompletion = completion
        lastSnapshot = nil
        let host = tab.committedURL?.host ?? tab.url?.host ?? ""
        let pageAtStart = tab.pageGeneration
        // A local file (Open File…): never read, not even a snapshot.
        guard Policy.mayReadPage(at: tab.committedURL ?? tab.url), Policy.mayReadPage(at: tab.liveWebView?.url) else {
            readGate.fail(read)
            status.stringValue = "not read"
            output.string = "The agent doesn't read files from this Mac. It works on web pages only."
            finishWaiting()
            return
        }
        // Known frozen (the "isn't responding" bar is up): say so now.
        if tab.unresponsive.isUnresponsive {
            readGate.fail(read)
            showNotResponding(host: host)
            finishWaiting()
            return
        }
        status.stringValue = "reading snapshot…"
        output.string = ""
        DispatchQueue.main.asyncAfter(deadline: .now() + AgentReadGate.timeout) { [weak self] in
            guard let self, self.readGate.timeOut(read) else { return }
            if self.provider?() === tab, tab.pageGeneration == pageAtStart {
                self.showNotResponding(host: host)
            } else { // don't name a page the user has left
                self.status.stringValue = "page changed"
                self.output.string = AgentReadText.tabChanged
            }
            self.finishWaiting()
        }
        tab.snapshot { [weak self] result in
            guard let self else { return }
            // Same tab *and* same page: a tab that committed another page
            // meanwhile (typed address, link, back, reload) counts as another tab.
            let samePage = self.provider?() === tab && tab.pageGeneration == pageAtStart
            switch self.readGate.answer(read, sameTab: samePage) {
            case .use: break
            case .superseded, .late: return // a newer read reports, or the user was already told
            case .tabChanged:
                self.status.stringValue = "page changed"
                self.output.string = AgentReadText.tabChanged
                self.finishWaiting()
                return
            }
            defer { self.finishWaiting() }
            switch result {
            case .failure(let error):
                self.status.stringValue = "error"
                self.output.string = "Could not read the page: \(error.localizedDescription)"
            case .success(let json):
                guard let snap = try? JSONDecoder().decode(PageSnapshot.self, from: Data(json.utf8)) else {
                    self.status.stringValue = "error"
                    self.output.string = "Snapshot could not be decoded."
                    break
                }
                self.lastSnapshot = snap
                let clean = snap.sanitized()
                self.status.stringValue = "\(clean.host.isEmpty ? "local page" : clean.host) · \(clean.elements.count) elements · \(snap.hiddenTextDropped) hidden dropped"
                if let instruction, !instruction.trimmingCharacters(in: .whitespaces).isEmpty {
                    self.output.string = "INSTRUCTION (trusted): \(instruction)\n\n" + MockPlanner.respond(to: instruction, snapshot: snap)
                } else {
                    self.output.string = Self.render(clean)
                }
            }
        }
    }

    /// The tab shown or its page changed: what was read no longer describes
    /// it, so nothing can be planned against it. A read in flight is dropped
    /// by the gate when it answers.
    func pageChanged() {
        guard lastSnapshot != nil else { return }
        lastSnapshot = nil
        status.stringValue = "page changed"
        output.string = AgentReadText.tabChanged
    }

    private func showNotResponding(host: String) {
        status.stringValue = "page not responding"
        output.string = AgentReadText.notResponding(host: host)
    }

    static func render(_ s: PageSnapshot) -> String {
        var out = "DATA (untrusted, from the page)\n"
        out += "title: \(s.title)\nurl: \(s.url.isEmpty ? "(local)" : s.url)\n"
        out += "hidden text dropped: \(s.hiddenTextDropped)\n\n"
        if !s.headings.isEmpty { out += "headings:\n" + s.headings.prefix(12).map { "  · \($0)" }.joined(separator: "\n") + "\n\n" }
        out += "elements:\n" + s.elements.prefix(25).map { "  [\($0.id)] \($0.role): \($0.name)" }.joined(separator: "\n")
        out += "\n\ntext:\n" + String(s.text.prefix(1200))
        return out
    }
}
