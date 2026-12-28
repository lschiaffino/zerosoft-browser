import Testing
@testable import BrowserCore

struct PageTitleTests {
    @Test func plainTitlesAreUntouched() {
        #expect(PageTitle.clean("GitHub · Build software") == "GitHub · Build software")
        #expect(PageTitle.clean("Café — Ñandú 日本語 مرحبا") == "Café — Ñandú 日本語 مرحبا")
    }

    @Test func bidiControlsCannotReorderTheTitle() {
        // Shown raw, this reads "Invoice ppa.pdf".
        #expect(PageTitle.clean("Invoice\u{202E}fdp.app") == "Invoice fdp.app")
        // Isolates and embeddings, and the implicit marks.
        #expect(PageTitle.clean("a\u{2067}b\u{2069}c\u{202B}d\u{202C}") == "a b c d")
        #expect(PageTitle.clean("x\u{200F}y\u{200E}z\u{061C}w") == "x y z w")
        let out = PageTitle.clean("\u{202E}\u{2066}\u{200F}Bank")!
        #expect(!out.unicodeScalars.contains { (0x202A...0x202E).contains($0.value) || (0x2066...0x2069).contains($0.value) })
        #expect(out == "Bank")
    }

    @Test func invisibleCharactersAreDropped() {
        // Zero-width space, word joiner, soft hyphen, BOM, tag characters.
        #expect(PageTitle.clean("Pay\u{200B}Pal\u{2060} Lo\u{00AD}gin\u{FEFF}\u{E0041}") == "PayPal Login")
        // Hangul fillers and braille blanks alone are not a title.
        #expect(PageTitle.clean("\u{3164}\u{115F}\u{FFA0}") == nil)
        #expect(PageTitle.clean("\u{2800}\u{2800}") == nil)
        #expect(PageTitle.clean("\u{200B}\u{200B}") == nil)
        #expect(PageTitle.clean("   ") == nil)
        #expect(PageTitle.clean("") == nil)
        #expect(PageTitle.clean(nil) == nil)
    }

    @Test func oneLineWithCollapsedSpaces() {
        #expect(PageTitle.clean("Line1\nLine2\r\n\tLine3") == "Line1 Line2 Line3")
        #expect(PageTitle.clean("A\u{2028}B\u{2029}C\u{0085}D") == "A B C D")
        // Thousands of newlines can't push the real title out of the tab.
        #expect(PageTitle.clean(String(repeating: "\n", count: 5000) + "Real") == "Real")
        // Past the scan cap nothing more is read: the tab falls back to the host.
        #expect(PageTitle.clean(String(repeating: "\u{200B}", count: PageTitle.maxScanned) + "Late") == nil)
        #expect(PageTitle.clean("  spaced \u{00A0}\u{3000} out  ") == "spaced out")
    }

    @Test func emojiAndScriptsThatNeedJoinersSurvive() {
        #expect(PageTitle.clean("👩‍💻 Dev") == "👩‍💻 Dev")
        #expect(PageTitle.clean("❤️ Love") == "❤️ Love") // variation selector kept
        #expect(PageTitle.clean("می\u{200C}خواهم") == "می\u{200C}خواهم") // ZWNJ in Persian
        #expect(PageTitle.clean("🇦🇷 Argentina") == "🇦🇷 Argentina")
    }

    @Test func joinersAndMarksAloneAreNotATitle() {
        #expect(PageTitle.clean("\u{200D}") == nil)
        #expect(PageTitle.clean("\u{200C}\u{200C}\n\u{200D}") == nil)
        #expect(PageTitle.clean("\u{FE0F}\u{FE0F}") == nil)
        #expect(PageTitle.clean("\u{0301}\u{0301}") == nil)
    }

    @Test func flagsKeycapsAndArabicSignsSurvive() {
        let scotland = "\u{1F3F4}\u{E0067}\u{E0062}\u{E0073}\u{E0063}\u{E0074}\u{E007F}"
        #expect(PageTitle.clean(scotland + " Scotland") == scotland + " Scotland")
        // A stray tag run not after the black flag is invisible text: dropped.
        #expect(PageTitle.clean("Pay\u{E0070}\u{E0061}\u{E007F}Pal") == "PayPal")
        #expect(PageTitle.clean("1️⃣ First") == "1️⃣ First")
        #expect(PageTitle.clean("👍🏽 ok") == "👍🏽 ok")
        #expect(PageTitle.clean("\u{06DD}١") == "\u{06DD}١")
    }

    @Test func cleaningIsIdempotent() {
        for raw in ["Invoice\u{202E}fdp.app", " a \n\n b\u{200B} ", "Z" + String(repeating: "\u{0301}", count: 50), "👩‍💻\u{3164}x"] {
            let once = PageTitle.clean(raw)
            #expect(PageTitle.clean(once) == once)
        }
    }

    @Test func zalgoStacksAreCapped() {
        let zalgo = "Z" + String(repeating: "\u{0301}", count: 500) + "ok"
        let out = PageTitle.clean(zalgo)!
        #expect(out.unicodeScalars.count == 1 + PageTitle.maxMarksPerLetter + 2)
        #expect(out.hasSuffix("ok"))
        // Normal accents are kept.
        #expect(PageTitle.clean("e\u{0301}") == "e\u{0301}")
    }

    @Test func longTitlesAreCapped() {
        #expect(PageTitle.clean(String(repeating: "t", count: 10_000))?.count == PageTitle.maxLength)
        #expect(PageTitle.clean("abcdef", maxLength: 3) == "abc")
        #expect(PageTitle.clean("ab   cdef", maxLength: 3) == "ab")
        #expect(PageTitle.clean("abc", maxLength: 0) == nil)
    }

    @Test func historyAndBookmarksUseTheSameRules() {
        var h = History()
        let u = URL(string: "https://a.test/")!
        h.record(u, title: "Invoice\u{202E}fdp.app\u{200B}", typed: false, at: Date())
        #expect(h.entries["https://a.test/"]?.title == "Invoice fdp.app")
        #expect(Bookmarks.title("Invoice\u{202E}fdp.app\u{200B}", for: "https://a.test/") == "Invoice fdp.app")
        #expect(Bookmarks.title("\u{200D}", for: "https://a.test/") == History.displayForm("https://a.test/"))
        // A run of blank lines no longer hides the title from bookmarks either.
        #expect(Bookmarks.title(String(repeating: "\n", count: 1500) + "Real", for: "https://a.test/") == "Real")
    }
}

import Foundation
