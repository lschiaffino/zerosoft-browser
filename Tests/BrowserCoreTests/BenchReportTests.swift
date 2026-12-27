import Testing
@testable import BrowserCore

@Suite struct BenchReportTests {
    @Test func lineIsSingleLineSortedJSONThatRoundTrips() {
        let r = BenchReport(tabs: 5, loaded: 5, suspended: 4, startupMs: 210, firstLoadMs: 380, appPid: 42, webPids: [43, 44])
        let line = r.line()
        #expect(line.hasPrefix("bench: {\"appPid\":42,"))
        #expect(!line.contains("\n"))
        #expect(BenchReport.parse(line) == r)
    }

    @Test func scriptFieldsAreGreppable() {
        // scripts/bench.sh extracts these with sed; keep them plain integers.
        let line = BenchReport(tabs: 1, loaded: 1, startupMs: -1, firstLoadMs: 99, appPid: 1, webPids: []).line()
        #expect(line.contains("\"startupMs\":-1"))
        #expect(line.contains("\"firstLoadMs\":99"))
    }

    @Test func rejectsOtherLines() {
        #expect(BenchReport.parse("content blocker: ready") == nil)
        #expect(BenchReport.parse("bench: not json") == nil)
    }
}
