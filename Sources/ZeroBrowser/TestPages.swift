import Foundation

/// Test aid for the e2e suites that load pages served on loopback.
enum TestPages {
    /// `page` with a `run=<UUID>` query added (existing items kept): WebKit's
    /// disk cache can't answer with another suite's page served earlier on
    /// the same port (8791 is shared by --hang-test, --bookmark-test and
    /// --private-test). Serve pages with scripts/serve-test-pages.py, which
    /// also makes every subresource uncacheable.
    static func fresh(_ page: URL) -> URL {
        guard var c = URLComponents(url: page, resolvingAgainstBaseURL: false) else { return page }
        c.queryItems = (c.queryItems ?? []) + [URLQueryItem(name: "run", value: UUID().uuidString)]
        return c.url ?? page
    }
}
