import Foundation
import Testing
@testable import BrowserCore

@Suite struct CompileProgressTests {
    @Test func finishesOnTheLastList() {
        var p = CompileProgress(["starter", "easyprivacy", "easylist"])
        #expect(!p.isFinished)
        var r = p.done("easylist"); #expect(!r)
        r = p.done("easylist"); #expect(!r) // repeated
        r = p.done("unknown"); #expect(!r)
        r = p.done("starter"); #expect(!r)
        #expect(p.awaits("easyprivacy") && !p.awaits("starter"))
        r = p.done("easyprivacy"); #expect(r)
        #expect(p.isFinished && p.timedOut.isEmpty)
        r = p.timeOut(); #expect(!r) // the watchdog firing afterwards does nothing
        #expect(p.timedOut.isEmpty)
    }

    @Test func timeOutLeavesTheMissingListsOut() {
        var p = CompileProgress(["starter", "easyprivacy", "easylist", "easylist-hiding"])
        _ = p.done("starter")
        _ = p.done("easyprivacy")
        var r = p.timeOut(); #expect(r)
        #expect(p.isFinished)
        #expect(p.timedOut == ["easylist", "easylist-hiding"])
        // A late answer is not taken, and doesn't finish anything again.
        #expect(!p.awaits("easylist"))
        r = p.done("easylist"); #expect(!r)
        r = p.timeOut(); #expect(!r)
    }

    @Test func nothingToWaitFor() {
        var p = CompileProgress([])
        #expect(p.isFinished)
        let r = p.timeOut(); #expect(!r)
    }

    @Test func texts() {
        #expect(CompileProgress.summary(rules: 10, unfinished: [])
                == "Tracker and ad blocking: 10 rules (starter list, EasyPrivacy and EasyList) compiled into WebKit")
        #expect(CompileProgress.summary(rules: 57, unfinished: ["easylist"])
                == "Tracker and ad blocking: 57 rules compiled into WebKit. EasyList didn't finish compiling and is off until the next launch")
        #expect(CompileProgress.summary(rules: 0, unfinished: ["easylist", "easylist-hiding", "starter"]).hasSuffix(
            "EasyList, EasyList element hiding and the starter list didn't finish compiling and are off until the next launch"))
        #expect(CompileProgress.shieldNote(unfinished: []) == "")
        #expect(CompileProgress.shieldNote(unfinished: ["starter"]) == " The starter list didn't finish compiling: off until the next launch.")
    }
}
