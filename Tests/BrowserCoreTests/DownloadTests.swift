import Foundation
import Testing
@testable import BrowserCore

@Suite struct DownloadNamingTests {
    let site = URL(string: "https://files.test/dl/report.pdf?x=1")!

    @Test func keepsOrdinaryNames() {
        #expect(DownloadNaming.sanitize("Quarterly report.pdf", url: site) == "Quarterly report.pdf")
        #expect(DownloadNaming.sanitize("informe año 2026.xlsx", url: site) == "informe año 2026.xlsx")
        #expect(DownloadNaming.sanitize(nil, url: site) == "report.pdf")
        #expect(DownloadNaming.sanitize("", url: URL(string: "https://files.test/dl/a%20b.zip")) == "a b.zip")
    }

    @Test func pathTraversalAndSeparatorsCantEscapeTheFolder() {
        #expect(DownloadNaming.sanitize("../../../Library/LaunchAgents/evil.plist", url: site) == "evil.plist")
        #expect(DownloadNaming.sanitize("..\\..\\evil.exe", url: site) == "evil.exe")
        #expect(DownloadNaming.sanitize("%2e%2e%2fsecret.txt", url: site) == "secret.txt")
        #expect(DownloadNaming.sanitize("a:b.txt", url: site) == "a-b.txt")
        #expect(DownloadNaming.sanitize("/", url: site) == "report.pdf")
    }

    @Test func hiddenAndSpoofedNamesAreDefused() {
        // Right-to-left override: Finder would show "invoiceppa.pdf" for an app.
        #expect(DownloadNaming.sanitize("invoice\u{202E}fdp.app", url: site) == "invoicefdp.app")
        #expect(DownloadNaming.sanitize("re\u{200B}port\u{0007}.pdf", url: site) == "report.pdf")
        #expect(DownloadNaming.sanitize(".bash_profile", url: site) == "bash_profile")
        #expect(DownloadNaming.sanitize("...", url: site) == "report.pdf")
        #expect(DownloadNaming.sanitize("...", url: URL(string: "https://files.test/")) == "files.test download")
        #expect(DownloadNaming.sanitize("-rf.sh", url: site) == "rf.sh")
        #expect(DownloadNaming.sanitize("file.pdf.", url: site) == "file.pdf")
        #expect(DownloadNaming.sanitize(". .bashrc", url: site) == "bashrc")
        #expect(DownloadNaming.sanitize("a\u{061C}b\u{00AD}c\u{2028}d\u{3164}e\u{180E}.txt", url: site) == "abcde.txt")
        #expect(DownloadNaming.sanitize("invoice.pdf" + String(repeating: " ", count: 80) + ".command", url: site) == "invoice.pdf .command")
        #expect(DownloadNaming.sanitize(nil, url: URL(string: "https://files.test/")) == "files.test download")
        #expect(DownloadNaming.sanitize(nil, url: nil) == "download")
    }

    @Test func longNamesKeepTheirExtension() {
        let n = DownloadNaming.sanitize(String(repeating: "a", count: 500) + ".tar.gz", url: site)
        #expect(n.utf8.count <= DownloadNaming.maxNameBytes)
        #expect(n.hasSuffix(".tar.gz"))
        let multi = DownloadNaming.sanitize(String(repeating: "ñ", count: 300) + ".zip", url: site)
        #expect(multi.utf8.count <= DownloadNaming.maxNameBytes && multi.hasSuffix(".zip"))
    }

    @Test func uniqueNamesNeverOverwrite() {
        var taken: Set<String> = ["report.pdf", "report 2.pdf", "data.tar.gz", "README"]
        #expect(DownloadNaming.unique("report.pdf", exists: taken.contains) == "report 3.pdf")
        #expect(DownloadNaming.unique("data.tar.gz", exists: taken.contains) == "data 2.tar.gz")
        #expect(DownloadNaming.unique("README", exists: taken.contains) == "README 2")
        #expect(DownloadNaming.unique("new.txt", exists: taken.contains) == "new.txt")
        #expect(DownloadNaming.unique("Version 2.0 notes", exists: { _ in false }) == "Version 2.0 notes")
        taken.insert("Version 2.0 notes")
        #expect(DownloadNaming.unique("Version 2.0 notes", exists: taken.contains) == "Version 2.0 notes 2")
    }
}

@Suite struct DownloadConsentTests {
    @Test func asksOnceThenRemembers() {
        var c = DownloadConsent()
        #expect(c.decide(site: "a.test") == .ask)
        c.allow("a.test")
        #expect(c.decide(site: "a.test") == .allow)
        #expect(c.decide(site: "b.test") == .ask)
        c.deny("b.test")
        #expect(c.decide(site: "b.test") == .deny) // never asked again: no nagging
        c.allow("b.test")
        #expect(c.decide(site: "b.test") == .allow)
    }

    @Test func answersArePerExactSiteAndHostlessPagesAlwaysAsk() {
        var c = DownloadConsent()
        c.deny("Evil.test.")
        #expect(c.decide(site: "evil.test") == .deny)      // spellings normalized
        #expect(c.decide(site: "a2.evil.test") == .ask)    // no suffix guessing
        c.deny("x.github.io")
        #expect(c.decide(site: "y.github.io") == .ask)     // a shared host can't block its neighbours
        c.allow("files.example.co.uk")
        #expect(c.decide(site: "other.co.uk") == .ask)
        // Sandboxed / data: frames have no host: never remembered.
        c.allow("")
        #expect(c.decide(site: "") == .ask)
    }

    @Test func siteIsThePageThatStartedIt() {
        #expect(DownloadConsent.site(page: URL(string: "https://Shop.test/p"), file: URL(string: "https://cdn.test/f.zip")) == "shop.test")
        #expect(DownloadConsent.site(page: nil, file: URL(string: "https://cdn.test/f.zip")) == "cdn.test")
        #expect(DownloadConsent.site(page: nil, file: nil) == "")
    }
}
