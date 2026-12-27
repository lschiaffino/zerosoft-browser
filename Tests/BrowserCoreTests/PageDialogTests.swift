import Foundation
import Testing
@testable import BrowserCore

@Suite struct PageDialogGateTests {
    @Test func firstDialogHasNoCheckboxLaterOnesDo() {
        var gate = PageDialogGate()
        #expect(gate.decide(site: "a.test", isFrontTab: true, busy: false) == .show(offerBlock: false))
        gate.didShow()
        #expect(gate.decide(site: "a.test", isFrontTab: true, busy: false) == .show(offerBlock: true))
    }

    @Test func backgroundTabsAndBusyWindowsNeverShowOne() {
        let gate = PageDialogGate()
        #expect(gate.decide(site: "a.test", isFrontTab: false, busy: false) == .suppress)
        #expect(gate.decide(site: "a.test", isFrontTab: true, busy: true) == .suppress)
    }

    @Test func blockSilencesTheTabUntilTheUserTypesAnAddress() {
        var gate = PageDialogGate()
        gate.didShow()
        gate.block(site: "Scam.TEST")
        // Page-started hops to random subdomains or other sites stay silent.
        #expect(gate.decide(site: "scam.test", isFrontTab: true, busy: false) == .suppress)
        #expect(gate.decide(site: "x7f3.scam.test", isFrontTab: true, busy: false) == .suppress)
        #expect(gate.decide(site: "other.test", isFrontTab: true, busy: false) == .suppress)
        // The user types an address: other sites may talk again, the silenced one never.
        gate.userNavigated()
        #expect(gate.decide(site: "other.test", isFrontTab: true, busy: false) == .show(offerBlock: false))
        #expect(gate.decide(site: "scam.test", isFrontTab: true, busy: false) == .suppress)
    }

    @Test func endlessLoopStopsAtTheCapUntilTheUserTypesAnAddress() {
        var gate = PageDialogGate()
        for _ in 0..<PageDialogGate.maxPerPage {
            #expect(gate.decide(site: "loop\(Int.random(in: 0...9)).test", isFrontTab: true, busy: false) != .suppress)
            gate.didShow()
        }
        #expect(gate.decide(site: "fresh.test", isFrontTab: true, busy: false) == .suppress)
        gate.userNavigated()
        #expect(gate.decide(site: "loop.test", isFrontTab: true, busy: false) == .show(offerBlock: false))
    }
}

@Suite struct PageDialogTextTests {
    @Test func titleNamesTheRealOrigin() {
        #expect(PageDialogText.title(frameHost: "Bank.test", frameScheme: "https", topHost: "bank.test", isMainFrame: true) == "bank.test says")
        // An ad iframe can't speak as the page around it.
        #expect(PageDialogText.title(frameHost: "ads.test", frameScheme: "https", topHost: "bank.test", isMainFrame: false)
                == "An embedded page on ads.test says")
        #expect(PageDialogText.title(frameHost: "bank.test", frameScheme: "https", topHost: "bank.test", isMainFrame: false) == "bank.test says")
        #expect(PageDialogText.title(frameHost: "", frameScheme: "data", topHost: "bank.test", isMainFrame: false) == "An embedded page says")
        #expect(PageDialogText.title(frameHost: nil, frameScheme: "about", topHost: nil, isMainFrame: true) == "This page says")
        #expect(PageDialogText.title(frameHost: "", frameScheme: "file", topHost: "", isMainFrame: true) == "This file says")
        // CSP-sandboxed top page: opaque origin, still named by its URL.
        #expect(PageDialogText.title(frameHost: "", frameScheme: "", topHost: "sandboxed.test", isMainFrame: true) == "sandboxed.test says")
    }

    @Test func messageDropsBidiTricksAndInvisibles() {
        // RLO makes "Call 1-800-555-0199" read differently; zero-width chars hide words.
        #expect(PageDialogText.message("Pay\u{202E}moc.evil\u{202C} now") == "Paymoc.evil now")
        #expect(PageDialogText.message("a\u{200B}b\u{2066}c\u{2069}d\u{0007}e\u{00AD}f\u{3164}g") == "abcdefg")
        #expect(PageDialogText.message("tab\there\r\nnext") == "tab here\nnext")
        #expect(PageDialogText.message("👩‍💻 ok") == "👩‍💻 ok")
        #expect(PageDialogText.message("¿Seguro? 日本語 हिंदी") == "¿Seguro? 日本語 हिंदी")
        #expect(PageDialogText.message("می\u{200C}خواهم") == "می\u{200C}خواهم") // Persian needs ZWNJ
        #expect(PageDialogText.message("ผู้ใหญ่ क्षत्रिय") == "ผู้ใหญ่ क्षत्रिय")
    }

    @Test func messageCantPushTextOutOfSight() {
        #expect(PageDialogText.message("\n\n\ntop\n\n\n\n\n\nbottom\n\n") == "top\n\nbottom")
        let many = (1...100).map { "line \($0)" }.joined(separator: "\n")
        let shown = PageDialogText.message(many)
        #expect(shown.split(separator: "\n").count == PageDialogText.maxLines)
        #expect(shown.hasSuffix("…"))
        let long = PageDialogText.message(String(repeating: "A", count: 10_000))
        #expect(long.count == PageDialogText.maxMessage + 1)
        #expect(long.hasSuffix("…"))
        #expect(PageDialogText.message("short") == "short")
        // Lines of non-breaking or ideographic spaces and braille blanks are blank too.
        #expect(PageDialogText.message("a\n\u{00A0}\n\u{3000}\n\u{2800}\n\u{2003}\nb") == "a\n\nb")
    }

    @Test func hugeOrStackedTextIsCutBeforeItIsScanned() {
        // One "character" with a million combining marks: a grapheme count would never cut it.
        let zalgo = PageDialogText.message("a" + String(repeating: "\u{0301}", count: 1_000_000) + "b")
        #expect(zalgo.unicodeScalars.count <= PageDialogText.maxMarksPerLetter + 2)
        let big = String(repeating: "x", count: 20_000_000)
        let start = Date()
        let huge = PageDialogText.message(big)
        #expect(Date().timeIntervalSince(start) < 0.5)
        #expect(huge.count == PageDialogText.maxMessage + 1)
        #expect(PageDialogText.defaultValue("a" + String(repeating: "\u{0301}", count: 100_000)).unicodeScalars.count <= 5)
        // Joiners between marks don't start a new letter: the tower stays capped.
        let joined = PageDialogText.message("a" + String(repeating: "\u{0301}\u{0301}\u{0301}\u{0301}\u{200D}", count: 1200))
        #expect(joined.unicodeScalars.filter { $0.value == 0x0301 }.count <= PageDialogText.maxMarksPerLetter)
    }

    @Test func promptDefaultIsOneCappedLine() {
        #expect(PageDialogText.defaultValue(nil) == "")
        #expect(PageDialogText.defaultValue("a\nb\u{202E}c") == "a bc")
        #expect(PageDialogText.defaultValue(String(repeating: "x", count: 5000)).count == PageDialogText.maxDefaultValue)
    }

    @Test func folderUploadSaysHowMany() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zs-folder-\(UUID().uuidString)")
        let sub = dir.appendingPathComponent("sub")
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for path in ["a.txt", ".hidden", "sub/b.txt"] { try Data("x".utf8).write(to: dir.appendingPathComponent(path)) }
        #expect(FolderCount.regularFiles(in: [dir], cap: 100) == 3)
        #expect(FolderCount.regularFiles(in: [dir], cap: 2) == 2)
        #expect(FileChooserText.folderQuestion(count: 1234, folders: ["Photos"], site: "drive.test").title == "Upload 1,234 files to drive.test?")
        #expect(FileChooserText.folderQuestion(count: 1, folders: ["x"], site: "").title == "Upload 1 file to this page?")
        #expect(FileChooserText.folderQuestion(count: 10_000, folders: ["x"], site: "a.test").title == "Upload 10,000 or more files to a.test?")
        #expect(FileChooserText.folderQuestion(count: 2, folders: ["ev\u{202E}il"], site: "a.test").detail.contains("\u{201C}evil\u{201D}"))
        #expect(FileChooserText.folderQuestion(count: 9, folders: ["a", "b", "c"], site: "a.test").detail.contains("3 folders"))
    }

    @Test func folderQuestionNamesTheFrameThatGetsTheFiles() {
        #expect(FileChooserText.receiver(frameHost: "mail.test", topHost: "mail.test", isMainFrame: true) == "mail.test")
        #expect(FileChooserText.receiver(frameHost: "ads.test", topHost: "mail.test", isMainFrame: false) == "ads.test, embedded in mail.test")
        #expect(FileChooserText.receiver(frameHost: "", topHost: "mail.test", isMainFrame: false) == "an embedded page in mail.test")
        #expect(FileChooserText.receiver(frameHost: "", topHost: "sandboxed.test", isMainFrame: true) == "sandboxed.test")
    }

    @Test func fileChooserSaysWhoAsks() {
        #expect(FileChooserText.message(frameHost: "mail.test", topHost: "mail.test", isMainFrame: true, multiple: false, directories: false)
                == "Choose a file to share with mail.test")
        #expect(FileChooserText.message(frameHost: "upload.test", topHost: "mail.test", isMainFrame: false, multiple: true, directories: false)
                == "Choose files to share with upload.test, embedded in mail.test")
        #expect(FileChooserText.message(frameHost: "", topHost: "mail.test", isMainFrame: false, multiple: false, directories: true)
                == "Choose a folder to share with an embedded page")
    }
}

@Suite struct DialogThrottleTests {
    @Test func aFewSuppressedDialogsAreAnsweredAtOnce() {
        var t = DialogThrottle()
        for i in 0..<DialogThrottle.freeBurst { #expect(t.delay(now: 100 + Double(i) * 0.001) == 0) }
    }

    @Test func aLoopBacksOffExponentiallyUpToTheCap() {
        var t = DialogThrottle()
        var now = 100.0
        var delays: [TimeInterval] = []
        for _ in 0..<20 {
            let d = t.delay(now: now)
            delays.append(d)
            now += d + 0.0001 // the page asks again as soon as it gets its answer
        }
        #expect(delays[3] == DialogThrottle.firstDelay)
        #expect(delays[4] == DialogThrottle.firstDelay * 2)
        #expect(delays.last == DialogThrottle.maxDelay)
        // A 2-second `while (true) confirm()` gets about a dozen answers, not thousands.
        var t2 = DialogThrottle()
        var clock = 0.0, answers = 0
        while clock < 2 { clock += t2.delay(now: clock) + 0.0001; answers += 1 }
        #expect(answers < 15)
    }

    @Test func aPauseOrAUserActionStartsOver() {
        var t = DialogThrottle()
        for i in 0..<10 { _ = t.delay(now: 100 + Double(i) * 0.01) }
        #expect(t.delay(now: 100.2) > 0)
        #expect(t.delay(now: 100.2 + DialogThrottle.resetAfter + 0.1) == 0)
        for i in 0..<10 { _ = t.delay(now: 200 + Double(i) * 0.01) }
        t.reset()
        #expect(t.delay(now: 200.2) == 0)
    }

    @Test func aHungPagesProcessEndsOnlyWhenItIsItsOwn() {
        #expect(HungPagePolicy.shouldEndProcess(looping: true, pid: 42, otherTabPIDs: [7, 8], hasRelatedTabs: false))
        #expect(!HungPagePolicy.shouldEndProcess(looping: false, pid: 42, otherTabPIDs: [], hasRelatedTabs: false))
        // Shared with another tab (e.g. its popup or opener): never.
        #expect(!HungPagePolicy.shouldEndProcess(looping: true, pid: 42, otherTabPIDs: [42], hasRelatedTabs: false))
        #expect(!HungPagePolicy.shouldEndProcess(looping: true, pid: 42, otherTabPIDs: [], hasRelatedTabs: true))
        // Unknown process: never.
        #expect(!HungPagePolicy.shouldEndProcess(looping: true, pid: nil, otherTabPIDs: [], hasRelatedTabs: false))
        #expect(!HungPagePolicy.shouldEndProcess(looping: true, pid: 0, otherTabPIDs: [], hasRelatedTabs: false))
    }

    @Test func pacingTellsALoopFromAFewDialogs() {
        var t = DialogThrottle()
        #expect(!t.isPacing(now: 100))
        for i in 0..<DialogThrottle.freeBurst { _ = t.delay(now: 100 + Double(i) * 0.01) }
        #expect(!t.isPacing(now: 100.1)) // a few dialogs are not a loop
        _ = t.delay(now: 100.1)
        #expect(t.isPacing(now: 100.2))
        #expect(!t.isPacing(now: 100.1 + DialogThrottle.resetAfter + 0.1))
        t.reset()
        #expect(!t.isPacing(now: 100.2))
    }

    @Test func aClockGoingBackwardsStartsOverInsteadOfLockingUp() {
        var t = DialogThrottle()
        for i in 0..<10 { _ = t.delay(now: 100 + Double(i) * 0.01) }
        #expect(t.delay(now: 50) == 0)
    }
}
