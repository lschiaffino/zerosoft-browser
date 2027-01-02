import Foundation

/// Where a piece of data came from. Only `.user` may steer the agent.
public enum Origin: Hashable, Sendable {
    case user
    case page(host: String)
}

/// A value plus everywhere it came from (CaMeL-style provenance).
public struct Tracked<Value: Sendable>: Sendable {
    public var value: Value
    public var origins: Set<Origin>
    public init(_ value: Value, from origins: Set<Origin>) { self.value = value; self.origins = origins }
    public var isTrusted: Bool { origins == [.user] }
}

/// Actions the agent can propose. Execution happens only after `Policy.evaluate`.
public enum AgentAction: Sendable {
    case open(url: URL)
    case readPage(host: String)
    case click(elementID: Int, host: String, isWrite: Bool)
    case type(elementID: Int, host: String, text: Tracked<String>)
    case submit(host: String)
}

public enum Decision: Equatable, Sendable {
    case allow
    case confirm(String)
    case deny(String)
}

/// Per-task context, derived only from the trusted user instruction and from
/// explicit user consent — never from page content.
public struct TaskContext: Sendable {
    /// Hosts the user named (or implied by the tab they asked about).
    public var namedHosts: Set<String>
    /// Hosts where the user allowed the agent to use their logged-in session.
    public var sessionConsent: Set<String>
    public init(namedHosts: Set<String>, sessionConsent: Set<String> = []) {
        self.namedHosts = Set(namedHosts.map { $0.lowercased() })
        self.sessionConsent = Set(sessionConsent.map { $0.lowercased() })
    }
    func isNamed(_ host: String) -> Bool {
        let h = host.lowercased()
        return namedHosts.contains { h == $0 || h.hasSuffix("." + $0) }
    }
}

public enum Policy {
    /// Hosts the agent may never touch, regardless of instructions.
    static let forbiddenSchemes: Set<String> = ["file", "about", "javascript", "data", "blob", "zerosoft"]

    /// Whether the agent may read the page at `url` at all (before any
    /// per-site question): never a local file (File ▸ Open File…), whatever
    /// the instruction or the page says. Pages without an address (the
    /// browser's own local HTML) are judged by their callers.
    public static func mayReadPage(at url: URL?) -> Bool {
        guard let scheme = url?.scheme?.lowercased() else { return true }
        return scheme != "file"
    }

    public static func evaluate(_ action: AgentAction, in ctx: TaskContext) -> Decision {
        switch action {
        case .open(let url):
            guard let scheme = url.scheme?.lowercased(), !forbiddenSchemes.contains(scheme) else {
                return .deny("Scheme not allowed for the agent")
            }
            guard scheme == "https" else { return .deny("The agent only opens HTTPS pages") }
            guard let host = url.host else { return .deny("URL without host") }
            return ctx.isNamed(host) ? .allow : .confirm("Open \(host), a site you didn't mention")
        case .readPage(let host):
            return ctx.isNamed(host) ? .allow : .confirm("Read \(host), a site you didn't mention")
        case .click(_, let host, let isWrite):
            if !ctx.isNamed(host) { return .confirm("Act on \(host), a site you didn't mention") }
            return isWrite ? .confirm("This click changes something on \(host)") : .allow
        case .type(_, let host, let text):
            if !ctx.isNamed(host) { return .confirm("Type on \(host), a site you didn't mention") }
            let foreign = text.origins.contains { origin in
                if case .page(let h) = origin { return h.lowercased() != host.lowercased() }
                return false
            }
            if foreign { return .confirm("Copy data taken from another site into \(host)") }
            return .allow
        case .submit(let host):
            return .confirm("Submit a form on \(host)")
        }
    }
}
