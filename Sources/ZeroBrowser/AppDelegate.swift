import AppKit
import BrowserCore
import WebKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    var windows: [BrowserWindowController] = []
    /// Normal windows closed this session, newest last (ReopenWindow.swift). Memory only.
    var closedWindows = ClosedTabStack<ClosedWindow>(limit: ClosedWindows.limit)
    var selfTest: SelfTest?
    var bench: Bench?
    var keyTest: KeyTest?
    var injectionTest: InjectionTest?
    var historyTest: HistoryTest?
    var historyWindowTest: HistoryWindowTest?
    var downloadTest: DownloadTest?
    var findTest: FindTest?
    var dialogTest: DialogTest?
    var crashTest: CrashTest?
    var popupTest: PopupTest?
    var mediaTest: MediaTest?
    var hangTest: HangTest?
    var bookmarkTest: BookmarkTest?
    var zoomTest: ZoomTest?
    var audioTest: AudioTest?
    var autoplayTest: AutoplayTest?
    var linkStatusTest: LinkStatusTest?
    var pasteGoTest: PasteGoTest?
    var returnKeysTest: ReturnKeysTest?
    var selectionTest: SelectionSearchTest?
    var hideTest: HideTest?
    var blockingTest: BlockingTest?
    var watchdogTest: WatchdogTest?
    var lookalikeTest: LookalikeTest?
    var readerTest: ReaderTest?
    var fullscreenTest: FullscreenTest?
    var pipTest: PipTest?
    var geoTest: GeoTest?
    var linkTrackingTest: LinkTrackingTest?
    var linkClickTest: LinkClickTest?
    var trackerBench: TrackerBench?
    var pinTest: PinTest?
    var tabSearchTest: TabSearchTest?
    var closedWindowTest: ClosedWindowTest?
    var reorderTest: ReorderTest?
    var verticalTabsTest: VerticalTabsTest?
    var tabScrollTest: TabScrollTest?
    var tabGroupsTest: TabGroupsTest?
    var groupLinksTest: GroupLinksTest?
    var privateTest: PrivateTest?
    var siteDataTest: SiteDataTest?
    var settingsTest: SettingsTest?
    var printTest: PrintTest?
    var saveTest: SaveTest?
    var shareTest: ShareTest?
    var openFileTest: OpenFileTest?
    var dropTest: DropTest?
    var formTest: FormTest?
    var userInfoTest: UserInfoTest?

    /// Back from ⌘H: front tabs whose process died meanwhile reload now.
    func applicationDidUnhide(_ notification: Notification) {
        windows.forEach { $0.reloadCurrentIfCrashedWhileAway(); $0.askWaitingQuestionSoon() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let args = CommandLine.arguments
        let testMode = ["--selftest", "--keytest", "--bench", "--session-shot", "--injection-suite", "--history-test", "--historywindow-test", "--download-test", "--find-test", "--dialog-test", "--crash-test", "--popup-test", "--hang-test", "--bookmark-test", "--zoom-test", "--private-test", "--media-test", "--sitedata-test", "--settings-test", "--print-test", "--save-test", "--share-test", "--openfile-test", "--drop-test", "--form-test", "--userinfo-test","--audio-test", "--pin-test", "--tabsearch-test", "--closedwindow-test", "--reorder-test", "--verticaltabs-test", "--tabscroll-test", "--tabgroups-test", "--grouplinks-test", "--blocking-test", "--tracker-bench", "--watchdog-test", "--lookalike-test", "--linktracking-test", "--linkclick-test", "--reader-test", "--fullscreen-test", "--pip-test", "--geo-test", "--autoplay-test", "--linkstatus-test", "--pastego-test", "--returnkeys-test", "--selection-test", "--hide-test"].contains { args.contains($0) }
        // First, before anything reads a setting: tests never see or change
        // the user's real settings.
        if testMode {
            AppSettings.useTestSuite()
            // Clear History's data option and Manage Website Data… use an
            // in-memory store: a test never lists (or screenshots) the
            // user's real sites. A test may point it at its own store.
            let scratch = WKWebsiteDataStore.nonPersistent()
            HistoryMenu.websiteDataStore = { scratch }
        }
        NSApp.mainMenu = MainMenu.build()
        installTabKeyMonitor()
        if args.contains("--blocking-test") {
            ContentBlocker.shared.testRules = [BlockingTest.rule]
            // The test checks generic hiding too (off by default).
            ContentBlocker.shared.genericHiding = true
        }
        if args.contains("--watchdog-test") {
            // A fresh store (test rules), and EasyList's compile never answers.
            ContentBlocker.shared.testRules = [BlockingTest.rule]
            ContentBlocker.shared.hangForTest = WatchdogTest.hungInRun
            ContentBlocker.shared.compileTimeout = WatchdogTest.timeout
        }
        if let i = args.firstIndex(of: "--tracker-bench") {
            // Bad arguments stop here, before any window: a mistyped run never
            // falls through to a normal window with rules left out.
            guard let level = TrackerBench.level(args), i + 2 < args.count, !args[i + 1].hasPrefix("--"), !args[i + 2].hasPrefix("--") else {
                print("usage: ZeroBrowser --tracker-bench out.json sites.txt [--blocking none|starter|all]"); exit(2)
            }
            ContentBlocker.shared.skipStarter = level == .none
            ContentBlocker.shared.skipFilterLists = level != .all
        }
        ContentBlocker.shared.onStarterStuck = { [weak self] in
            for tab in self?.windows.flatMap(\.tabs) ?? [] { tab.setStartPageRulesText(StartPage.rulesText(nil)) }
        }
        ContentBlocker.shared.prepare()
        TabSuspender.shared.windows = { [weak self] in self?.windows.filter { !$0.tabs.isEmpty } ?? [] } // includes minimized windows
        TabSuspender.shared.start()

        // Partial files left by a crash or force-quit are never resumed: drop them.
        DownloadManager.cleanPartialFolder()
        if let d = args.firstIndex(of: "--downloads-dir"), d + 1 < args.count {
            DownloadManager.shared.folder = URL(fileURLWithPath: args[d + 1], isDirectory: true)
        }
        let sessionFile = args.firstIndex(of: "--session-file").flatMap { $0 + 1 < args.count ? URL(fileURLWithPath: args[$0 + 1]) : nil }
        // The private and settings tests start from empty throwaway files, never the real ones.
        if args.contains("--private-test") || args.contains("--settings-test") {
            let files = ["--session-file": SessionFile.defaultURL, "--history-file": HistoryManager.defaultURL, "--zoom-file": ZoomManager.defaultURL]
            for (flag, real) in files {
                guard let f = args.firstIndex(of: flag), f + 1 < args.count else { print("private-test: needs \(flag)"); exit(2) }
                let given = URL(fileURLWithPath: args[f + 1])
                guard given.standardizedFileURL.resolvingSymlinksInPath() != real.standardizedFileURL.resolvingSymlinksInPath() else {
                    print("test: refusing to use the real \(flag.dropFirst(2))"); exit(2)
                }
                try? FileManager.default.removeItem(at: given)
            }
        }
        SessionManager.shared.windows = { [weak self] in self?.windows ?? [] }
        SessionManager.shared.configure(testMode: testMode, customFile: sessionFile)
        let historyFile = args.firstIndex(of: "--history-file").flatMap { $0 + 1 < args.count ? URL(fileURLWithPath: args[$0 + 1]) : nil }
        // The zoom and history tests start from an empty throwaway history
        // file, never the real one (both clear history).
        if args.contains("--zoom-test") || args.contains("--history-test") || args.contains("--historywindow-test"), let historyFile {
            guard historyFile.standardizedFileURL.resolvingSymlinksInPath() != HistoryManager.defaultURL.standardizedFileURL.resolvingSymlinksInPath() else {
                print("test: refusing to use the real history file"); exit(2)
            }
            try? FileManager.default.removeItem(at: historyFile)
        }
        HistoryManager.shared.configure(testMode: testMode, customFile: historyFile)
        let bookmarksFile = args.firstIndex(of: "--bookmarks-file").flatMap { $0 + 1 < args.count ? URL(fileURLWithPath: args[$0 + 1]) : nil }
        // The bookmark test starts from an empty throwaway file every run.
        // Never the real bookmarks file.
        if args.contains("--bookmark-test"), let bookmarksFile {
            guard bookmarksFile.standardizedFileURL.resolvingSymlinksInPath() != BookmarkManager.defaultURL.standardizedFileURL.resolvingSymlinksInPath() else {
                print("bookmark-test: refusing to use the real bookmarks file"); exit(2)
            }
            try? FileManager.default.removeItem(at: bookmarksFile)
        }
        BookmarkManager.shared.configure(testMode: testMode, customFile: bookmarksFile)
        BookmarksBarSetting.persists = !testMode
        VerticalTabsSetting.persists = !testMode
        SiteDataManager.allowsDefaultStore = !testMode
        let zoomFile = args.firstIndex(of: "--zoom-file").flatMap { $0 + 1 < args.count ? URL(fileURLWithPath: args[$0 + 1]) : nil }
        if let zoomFile, zoomFile.standardizedFileURL.resolvingSymlinksInPath() == ZoomManager.defaultURL.standardizedFileURL.resolvingSymlinksInPath() {
            print("refusing to use the real zoom file in a test"); exit(2)
        }
        // The zoom test starts from an empty throwaway file every run.
        if args.contains("--zoom-test"), let zoomFile { try? FileManager.default.removeItem(at: zoomFile) }
        ZoomManager.shared.configure(testMode: testMode, customFile: zoomFile)
        // --hide-test without --hidden-file uses a throwaway file.
        let hiddenFile = args.firstIndex(of: "--hidden-file").flatMap { $0 + 1 < args.count ? URL(fileURLWithPath: args[$0 + 1]) : nil }
            ?? (args.contains("--hide-test") ? FileManager.default.temporaryDirectory.appendingPathComponent("zerosoft-hide-test.json") : nil)
        if let hiddenFile, hiddenFile.standardizedFileURL.resolvingSymlinksInPath() == HiddenItemsManager.defaultURL.standardizedFileURL.resolvingSymlinksInPath() {
            print("refusing to use the real hidden-items file in a test"); exit(2)
        }
        if args.contains("--hide-test"), let hiddenFile { try? FileManager.default.removeItem(at: hiddenFile) }
        HiddenItemsManager.shared.configure(testMode: testMode, customFile: hiddenFile)
        // Test aid for light/dark screenshots: --appearance dark|light.
        if let i = args.firstIndex(of: "--appearance"), i + 1 < args.count {
            NSApp.appearance = NSAppearance(named: args[i + 1] == "dark" ? .darkAqua : .aqua)
        }
        if let i = args.firstIndex(of: "--selftest"), i + 1 < args.count {
            let out = URL(fileURLWithPath: args[i + 1])
            let url = (i + 2 < args.count) ? URL(string: args[i + 2]) : nil
            let wc = BrowserWindowController(initialURL: url)
            windows.append(wc)
            wc.showWindow(nil)
            selfTest = SelfTest(controller: wc, output: out)
            selfTest?.siteInfo = args.contains("--site-info")
            // Test aid: pretend the user already chose "Continue" for this host.
            if let h = args.firstIndex(of: "--allow-http"), h + 1 < args.count { SiteExceptionStore.shared.https.allowHTTP(for: args[h + 1]) }
            selfTest?.run()
        } else if let i = args.firstIndex(of: "--injection-suite"), i + 1 < args.count {
            let wc = BrowserWindowController(initialURL: nil, initialHTML: "<html></html>")
            windows.append(wc)
            wc.showWindow(nil)
            let test = InjectionTest(controller: wc, page: URL(fileURLWithPath: args[i + 1]))
            if let s = args.firstIndex(of: "--shot"), s + 1 < args.count { test.shot = URL(fileURLWithPath: args[s + 1]) }
            test.plantMarker = args.contains("--plant-marker")
            injectionTest = test
            // Starts once the placeholder page has loaded (blocker rules attached).
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { test.run() }
        } else if let i = args.firstIndex(of: "--download-test"), i + 2 < args.count, let page = URL(string: args[i + 2]) {
            let wc = BrowserWindowController(initialURL: nil)
            windows.append(wc)
            wc.showWindow(nil)
            downloadTest = DownloadTest(controller: wc, output: URL(fileURLWithPath: args[i + 1]), page: page)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.downloadTest?.run() }
        } else if let i = args.firstIndex(of: "--find-test"), i + 2 < args.count {
            let wc = BrowserWindowController(initialURL: nil, initialHTML: "<html></html>")
            windows.append(wc)
            wc.showWindow(nil)
            findTest = FindTest(controller: wc, output: URL(fileURLWithPath: args[i + 1]), page: URL(fileURLWithPath: args[i + 2]))
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.findTest?.run() }
        } else if let i = args.firstIndex(of: "--crash-test"), i + 2 < args.count, let page = URL(string: args[i + 2]) {
            let wc = BrowserWindowController(initialURL: nil)
            windows.append(wc)
            wc.showWindow(nil)
            crashTest = CrashTest(controller: wc, output: URL(fileURLWithPath: args[i + 1]), page: page)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.crashTest?.run() }
        } else if let i = args.firstIndex(of: "--popup-test"), i + 2 < args.count, let page = URL(string: args[i + 2]) {
            let wc = BrowserWindowController(initialURL: nil)
            windows.append(wc)
            wc.showWindow(nil)
            popupTest = PopupTest(controller: wc, output: URL(fileURLWithPath: args[i + 1]), page: page)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.popupTest?.run() }
        } else if let i = args.firstIndex(of: "--pin-test"), i + 2 < args.count, let page = URL(string: args[i + 2]) {
            let wc = BrowserWindowController(initialURL: nil)
            windows.append(wc)
            wc.showWindow(nil)
            pinTest = PinTest(controller: wc, output: URL(fileURLWithPath: args[i + 1]), page: page)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.pinTest?.run() }
        } else if let i = args.firstIndex(of: "--tabsearch-test"), i + 2 < args.count, let page = URL(string: args[i + 2]) {
            let wc = BrowserWindowController(initialURL: nil)
            show(wc)
            tabSearchTest = TabSearchTest(controller: wc, output: URL(fileURLWithPath: args[i + 1]), page: page)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.tabSearchTest?.run() }
        } else if let i = args.firstIndex(of: "--closedwindow-test"), i + 2 < args.count, let page = URL(string: args[i + 2]) {
            let wc = BrowserWindowController(initialURL: nil)
            show(wc)
            closedWindowTest = ClosedWindowTest(controller: wc, output: URL(fileURLWithPath: args[i + 1]), page: page)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.closedWindowTest?.run() }
        } else if let i = args.firstIndex(of: "--reorder-test"), i + 2 < args.count, let page = URL(string: args[i + 2]) {
            let wc = BrowserWindowController(initialURL: nil)
            windows.append(wc)
            wc.showWindow(nil)
            reorderTest = ReorderTest(controller: wc, output: URL(fileURLWithPath: args[i + 1]), page: page)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.reorderTest?.run() }
        } else if let i = args.firstIndex(of: "--verticaltabs-test"), i + 2 < args.count, let page = URL(string: args[i + 2]) {
            let wc = BrowserWindowController(initialURL: nil)
            show(wc)
            verticalTabsTest = VerticalTabsTest(controller: wc, output: URL(fileURLWithPath: args[i + 1]), page: page)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.verticalTabsTest?.run() }
        } else if let i = args.firstIndex(of: "--tabscroll-test"), i + 2 < args.count, let page = URL(string: args[i + 2]) {
            let wc = BrowserWindowController(initialURL: nil)
            show(wc)
            tabScrollTest = TabScrollTest(controller: wc, output: URL(fileURLWithPath: args[i + 1]), page: page)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.tabScrollTest?.run() }
        } else if let i = args.firstIndex(of: "--tabgroups-test"), i + 2 < args.count, let page = URL(string: args[i + 2]) {
            let wc = BrowserWindowController(initialURL: nil)
            show(wc)
            tabGroupsTest = TabGroupsTest(controller: wc, output: URL(fileURLWithPath: args[i + 1]), page: page)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.tabGroupsTest?.run() }
        } else if let i = args.firstIndex(of: "--grouplinks-test"), i + 2 < args.count, let page = URL(string: args[i + 2]) {
            let wc = BrowserWindowController(initialURL: nil)
            show(wc)
            groupLinksTest = GroupLinksTest(controller: wc, output: URL(fileURLWithPath: args[i + 1]), page: page)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.groupLinksTest?.run() }
        } else if let i = args.firstIndex(of: "--tracker-bench"), i + 2 < args.count {
            guard let list = try? String(contentsOfFile: args[i + 2], encoding: .utf8), let level = TrackerBench.level(args) else {
                print("tracker-bench: FAIL can't read \(args[i + 2])"); exit(2)
            }
            // A private window: an in-memory store, nothing kept or shared with the profile.
            let wc = BrowserWindowController(initialURL: nil, mode: .private)
            windows.append(wc)
            wc.showWindow(nil)
            trackerBench = TrackerBench(controller: wc, sites: TrackerReport.sites(fromList: list),
                                        output: URL(fileURLWithPath: args[i + 1]), level: level)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.trackerBench?.run() }
        } else if let i = args.firstIndex(of: "--blocking-test"), i + 2 < args.count, let page = URL(string: args[i + 2]) {
            let wc = BrowserWindowController(initialURL: nil)
            windows.append(wc)
            wc.showWindow(nil)
            blockingTest = BlockingTest(controller: wc, output: URL(fileURLWithPath: args[i + 1]), page: page)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.blockingTest?.run() }
        } else if let i = args.firstIndex(of: "--lookalike-test"), i + 1 < args.count {
            let wc = BrowserWindowController(initialURL: nil)
            windows.append(wc)
            wc.showWindow(nil)
            lookalikeTest = LookalikeTest(controller: wc, output: URL(fileURLWithPath: args[i + 1]))
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.lookalikeTest?.run() }
        } else if let i = args.firstIndex(of: "--linktracking-test"), i + 2 < args.count, let page = URL(string: args[i + 2]) {
            let wc = BrowserWindowController(initialURL: nil)
            windows.append(wc)
            wc.showWindow(nil)
            linkTrackingTest = LinkTrackingTest(controller: wc, output: URL(fileURLWithPath: args[i + 1]), page: page)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.linkTrackingTest?.run() }
        } else if let i = args.firstIndex(of: "--linkclick-test"), i + 2 < args.count, let page = URL(string: args[i + 2]) {
            let wc = BrowserWindowController(initialURL: nil)
            windows.append(wc)
            wc.showWindow(nil)
            linkClickTest = LinkClickTest(controller: wc, output: URL(fileURLWithPath: args[i + 1]), page: page)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.linkClickTest?.run() }
        } else if let i = args.firstIndex(of: "--watchdog-test"), i + 2 < args.count, let page = URL(string: args[i + 2]) {
            let wc = BrowserWindowController(initialURL: nil)
            windows.append(wc)
            wc.showWindow(nil)
            watchdogTest = WatchdogTest(controller: wc, output: URL(fileURLWithPath: args[i + 1]), page: page)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.watchdogTest?.run() }
        } else if let i = args.firstIndex(of: "--autoplay-test"), i + 2 < args.count, let page = URL(string: args[i + 2]) {
            let wc = BrowserWindowController(initialURL: nil)
            windows.append(wc)
            wc.showWindow(nil)
            autoplayTest = AutoplayTest(controller: wc, output: URL(fileURLWithPath: args[i + 1]), page: page)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.autoplayTest?.run() }
        } else if let i = args.firstIndex(of: "--linkstatus-test"), i + 2 < args.count, let page = URL(string: args[i + 2]) {
            let wc = BrowserWindowController(initialURL: nil)
            windows.append(wc)
            wc.showWindow(nil)
            linkStatusTest = LinkStatusTest(controller: wc, output: URL(fileURLWithPath: args[i + 1]), page: page)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.linkStatusTest?.run() }
        } else if let i = args.firstIndex(of: "--returnkeys-test"), i + 2 < args.count, let page = URL(string: args[i + 2]) {
            let wc = BrowserWindowController(initialURL: nil)
            windows.append(wc)
            wc.showWindow(nil)
            returnKeysTest = ReturnKeysTest(controller: wc, output: URL(fileURLWithPath: args[i + 1]), page: page)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.returnKeysTest?.run() }
        } else if let i = args.firstIndex(of: "--hide-test"), i + 2 < args.count, let page = URL(string: args[i + 2]) {
            let wc = BrowserWindowController(initialURL: nil)
            windows.append(wc)
            wc.showWindow(nil)
            hideTest = HideTest(controller: wc, output: URL(fileURLWithPath: args[i + 1]), page: page, file: hiddenFile)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.hideTest?.run() }
        } else if let i = args.firstIndex(of: "--selection-test"), i + 2 < args.count, let page = URL(string: args[i + 2]) {
            let wc = BrowserWindowController(initialURL: nil)
            windows.append(wc)
            wc.showWindow(nil)
            selectionTest = SelectionSearchTest(controller: wc, output: URL(fileURLWithPath: args[i + 1]), page: page)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.selectionTest?.run() }
        } else if let i = args.firstIndex(of: "--pastego-test"), i + 2 < args.count, let page = URL(string: args[i + 2]) {
            let wc = BrowserWindowController(initialURL: nil)
            windows.append(wc)
            wc.showWindow(nil)
            pasteGoTest = PasteGoTest(controller: wc, output: URL(fileURLWithPath: args[i + 1]), page: page)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.pasteGoTest?.run() }
        } else if let i = args.firstIndex(of: "--audio-test"), i + 2 < args.count, let page = URL(string: args[i + 2]) {
            let wc = BrowserWindowController(initialURL: nil)
            windows.append(wc)
            wc.showWindow(nil)
            audioTest = AudioTest(controller: wc, output: URL(fileURLWithPath: args[i + 1]), page: page)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.audioTest?.run() }
        } else if let i = args.firstIndex(of: "--media-test"), i + 2 < args.count, let page = URL(string: args[i + 2]) {
            let wc = BrowserWindowController(initialURL: nil)
            windows.append(wc)
            wc.showWindow(nil)
            mediaTest = MediaTest(controller: wc, output: URL(fileURLWithPath: args[i + 1]), page: page)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.mediaTest?.run() }
        } else if let i = args.firstIndex(of: "--bookmark-test"), i + 2 < args.count, let page = URL(string: args[i + 2]) {
            let wc = BrowserWindowController(initialURL: nil)
            windows.append(wc)
            wc.showWindow(nil)
            bookmarkTest = BookmarkTest(controller: wc, output: URL(fileURLWithPath: args[i + 1]), page: page)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.bookmarkTest?.run() }
        } else if let i = args.firstIndex(of: "--print-test"), i + 2 < args.count, let page = URL(string: args[i + 2]),
                  let d = args.firstIndex(of: "--print-dir"), d + 1 < args.count {
            let wc = BrowserWindowController(initialURL: nil)
            windows.append(wc)
            wc.showWindow(nil)
            printTest = PrintTest(controller: wc, output: URL(fileURLWithPath: args[i + 1]), page: page,
                                  dir: URL(fileURLWithPath: args[d + 1], isDirectory: true))
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.printTest?.run() }
        } else if let i = args.firstIndex(of: "--save-test"), i + 2 < args.count, let page = URL(string: args[i + 2]),
                  let d = args.firstIndex(of: "--save-dir"), d + 1 < args.count {
            let wc = BrowserWindowController(initialURL: nil)
            windows.append(wc)
            wc.showWindow(nil)
            saveTest = SaveTest(controller: wc, output: URL(fileURLWithPath: args[i + 1]), page: page,
                                dir: URL(fileURLWithPath: args[d + 1], isDirectory: true))
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.saveTest?.run() }
        } else if let i = args.firstIndex(of: "--share-test"), i + 2 < args.count, let page = URL(string: args[i + 2]) {
            let wc = BrowserWindowController(initialURL: nil)
            windows.append(wc)
            wc.showWindow(nil)
            shareTest = ShareTest(controller: wc, output: URL(fileURLWithPath: args[i + 1]), page: page)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.shareTest?.run() }
        } else if let i = args.firstIndex(of: "--openfile-test"), i + 2 < args.count {
            let wc = BrowserWindowController(initialURL: nil)
            windows.append(wc)
            wc.showWindow(nil)
            openFileTest = OpenFileTest(controller: wc, output: URL(fileURLWithPath: args[i + 1]),
                                        dir: URL(fileURLWithPath: args[i + 2], isDirectory: true))
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.openFileTest?.run() }
        } else if let i = args.firstIndex(of: "--drop-test"), i + 3 < args.count, let base = URL(string: args[i + 3]) {
            let wc = BrowserWindowController(initialURL: nil)
            windows.append(wc)
            wc.showWindow(nil)
            dropTest = DropTest(controller: wc, output: URL(fileURLWithPath: args[i + 1]),
                                dir: URL(fileURLWithPath: args[i + 2], isDirectory: true), base: base)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.dropTest?.run() }
        } else if let i = args.firstIndex(of: "--form-test"), i + 2 < args.count, let page = URL(string: args[i + 2]) {
            let wc = BrowserWindowController(initialURL: nil)
            windows.append(wc)
            wc.showWindow(nil)
            formTest = FormTest(controller: wc, output: URL(fileURLWithPath: args[i + 1]), page: page)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.formTest?.run() }
        } else if let i = args.firstIndex(of: "--userinfo-test"), i + 2 < args.count, let page = URL(string: args[i + 2]) {
            let wc = BrowserWindowController(initialURL: nil)
            windows.append(wc)
            wc.showWindow(nil)
            userInfoTest = UserInfoTest(controller: wc, output: URL(fileURLWithPath: args[i + 1]), page: page)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.userInfoTest?.run() }
        } else if let i = args.firstIndex(of: "--reader-test"), i + 2 < args.count, let page = URL(string: args[i + 2]) {
            let wc = BrowserWindowController(initialURL: nil)
            windows.append(wc)
            wc.showWindow(nil)
            readerTest = ReaderTest(controller: wc, output: URL(fileURLWithPath: args[i + 1]), page: page)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.readerTest?.run() }
        } else if let i = args.firstIndex(of: "--fullscreen-test"), i + 2 < args.count, let page = URL(string: args[i + 2]) {
            let wc = BrowserWindowController(initialURL: nil)
            windows.append(wc)
            wc.showWindow(nil)
            fullscreenTest = FullscreenTest(controller: wc, output: URL(fileURLWithPath: args[i + 1]), page: page)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.fullscreenTest?.run() }
        } else if let i = args.firstIndex(of: "--geo-test"), i + 2 < args.count, let page = URL(string: args[i + 2]) {
            let wc = BrowserWindowController(initialURL: nil)
            windows.append(wc)
            wc.showWindow(nil)
            geoTest = GeoTest(controller: wc, output: URL(fileURLWithPath: args[i + 1]), page: page)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.geoTest?.run() }
        } else if let i = args.firstIndex(of: "--pip-test"), i + 2 < args.count, let page = URL(string: args[i + 2]) {
            let wc = BrowserWindowController(initialURL: nil)
            windows.append(wc)
            wc.showWindow(nil)
            pipTest = PipTest(controller: wc, output: URL(fileURLWithPath: args[i + 1]), page: page)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.pipTest?.run() }
        } else if let i = args.firstIndex(of: "--zoom-test"), i + 2 < args.count, let page = URL(string: args[i + 2]) {
            let wc = BrowserWindowController(initialURL: nil)
            windows.append(wc)
            wc.showWindow(nil)
            zoomTest = ZoomTest(controller: wc, output: URL(fileURLWithPath: args[i + 1]), page: page, file: zoomFile)
            zoomTest?.hangURL = args.firstIndex(of: "--zoom-hang-url").flatMap { $0 + 1 < args.count ? URL(string: args[$0 + 1]) : nil }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.zoomTest?.run() }
        } else if let i = args.firstIndex(of: "--private-test"), i + 2 < args.count, let page = URL(string: args[i + 2]),
                  let sf = sessionFile, let zf = zoomFile {
            let wc = BrowserWindowController(initialURL: nil)
            show(wc)
            privateTest = PrivateTest(controller: wc, output: URL(fileURLWithPath: args[i + 1]), page: page, sessionFile: sf, zoomFile: zf)
            // Start page up; the test itself waits for history to load.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.privateTest?.run() }
        } else if let i = args.firstIndex(of: "--sitedata-test"), i + 2 < args.count, let page = URL(string: args[i + 2]) {
            // Its own private window only: no normal window, no real cookies.
            siteDataTest = SiteDataTest(output: URL(fileURLWithPath: args[i + 1]), page: page)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.siteDataTest?.run() }
        } else if let i = args.firstIndex(of: "--settings-test"), i + 2 < args.count, let page = URL(string: args[i + 2]),
                  let sf = sessionFile, let hf = historyFile, let zf = zoomFile {
            show(BrowserWindowController(initialURL: nil))
            settingsTest = SettingsTest(output: URL(fileURLWithPath: args[i + 1]), page: page, sessionFile: sf, historyFile: hf, zoomFile: zf)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.settingsTest?.run() }
        } else if let i = args.firstIndex(of: "--hang-test"), i + 2 < args.count, let page = URL(string: args[i + 2]) {
            let wc = BrowserWindowController(initialURL: nil)
            windows.append(wc)
            wc.showWindow(nil)
            hangTest = HangTest(controller: wc, output: URL(fileURLWithPath: args[i + 1]), page: page)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.hangTest?.run() }
        } else if let i = args.firstIndex(of: "--dialog-test"),i + 2 < args.count, let page = URL(string: args[i + 2]) {
            let wc = BrowserWindowController(initialURL: nil)
            windows.append(wc)
            wc.showWindow(nil)
            dialogTest = DialogTest(controller: wc, output: URL(fileURLWithPath: args[i + 1]), page: page)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.dialogTest?.run() }
        } else if let i = args.firstIndex(of: "--historywindow-test"), i + 1 < args.count {
            guard historyFile != nil else { print("historywindow-test: needs --history-file"); exit(2) }
            let wc = BrowserWindowController(initialURL: nil)
            windows.append(wc)
            wc.showWindow(nil)
            historyWindowTest = HistoryWindowTest(controller: wc, output: URL(fileURLWithPath: args[i + 1]))
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.historyWindowTest?.run() }
        } else if let i = args.firstIndex(of: "--history-test"), i + 1 < args.count {
            let wc = BrowserWindowController(initialURL: nil)
            windows.append(wc)
            wc.showWindow(nil)
            historyTest = HistoryTest(controller: wc, output: URL(fileURLWithPath: args[i + 1]))
            // Start page up; the test itself waits for history to load.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.historyTest?.run() }
        } else if let i = args.firstIndex(of: "--keytest"), i + 1 < args.count {
            let wc = BrowserWindowController(initialURL: nil, initialHTML: BenchPage.html(index: 0))
            windows.append(wc)
            wc.showWindow(nil)
            let url = (i + 2 < args.count) ? URL(string: args[i + 2]) : nil
            keyTest = KeyTest(controller: wc, output: URL(fileURLWithPath: args[i + 1]), url: url)
            keyTest?.run()
        } else if let i = args.firstIndex(of: "--bench") {
            let n = (i + 1 < args.count) ? Int(args[i + 1]) ?? 1 : 1
            let benchURL = args.firstIndex(of: "--bench-url").flatMap { $0 + 1 < args.count ? URL(string: args[$0 + 1]) : nil }
            let wc: BrowserWindowController
            // --restore (needs --bench-url): N tabs come back from a session
            // through the same path as a relaunch; only the selected one loads.
            let restoring = args.contains("--restore") ? benchURL.map { Bench.session(base: $0, tabs: n) } : nil
            if let restoring {
                wc = BrowserWindowController(initialURL: nil, restoring: restoring)
            } else {
                wc = BrowserWindowController(initialURL: nil, initialHTML: BenchPage.html(index: 0))
            }
            windows.append(wc)
            wc.showWindow(nil)
            bench = Bench(controller: wc, tabs: n, suspendAfterLoad: args.contains("--suspend"), restored: restoring != nil)
            if let s = args.firstIndex(of: "--shot"), s + 1 < args.count { bench?.shot = URL(fileURLWithPath: args[s + 1]) }
            bench?.baseURL = benchURL
            bench?.run(startupMs: Bench.msSinceProcessStart())
        } else if let session = SessionManager.shared.loadForRestore() {
            for w in session.windows { show(BrowserWindowController(initialURL: nil, restoring: w)) }
            if let i = args.firstIndex(of: "--session-shot"), i + 1 < args.count, let wc = windows.last {
                SessionShot.run(controller: wc, output: URL(fileURLWithPath: args[i + 1]))
            }
        } else {
            newWindow(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppSettings.cleanUpTestSuite()
        SessionManager.shared.saveNow()
        HistoryManager.shared.saveNow(wait: true)
        BookmarkManager.shared.flush()
        ZoomManager.shared.flush()
        HiddenItemsManager.shared.flush()
        DownloadManager.shared.cancelAll()
    }

    /// ⌘1…⌘9 and ⌃Tab / ⌃⇧Tab, handled before the web view sees them (like
    /// Safari and Chrome) without nine extra menu items.
    private func installTabKeyMonitor() {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // A page's dialog is a window sheet: ⌘W and the tab shortcuts still
            // work under it, so a dialog loop can't trap the user.
            if let wc = Self.controllerUnderPageDialog(NSApp.keyWindow) {
                return Self.handleKeyUnderPageDialog(event, in: wc) ? nil : event
            }
            // A full-screen page: browser shortcuts leave full screen first.
            if let (wc, tab) = BrowserWindowController.owner(ofFullscreenWindow: event.window ?? NSApp.keyWindow) {
                return BrowserWindowController.handleKeyInPageFullscreen(event, in: wc, tab: tab) ? nil : event
            }
            // The event's own window first (it is the key window for real
            // typing; synthesized test events name theirs).
            guard let wc = (event.window ?? NSApp.keyWindow)?.windowController as? BrowserWindowController else { return event }
            return Self.handleTabKey(event, in: wc) ? nil : event
        }
    }

    /// The browser window whose page dialog (alert/confirm/prompt or the
    /// folder question) is the key sheet. Not the system open panel: it has
    /// its own ⌘1…4 and ⌘W, and a page can't loop it (it needs a click).
    static func controllerUnderPageDialog(_ keyWindow: NSWindow?) -> BrowserWindowController? {
        guard let sheet = keyWindow, !(sheet is NSOpenPanel),
              let wc = sheet.sheetParent?.windowController as? BrowserWindowController, wc.pageDialog?.sheet === sheet else { return nil }
        return wc
    }

    /// ⌘W closes the tab (and its dialog); ⌘1…9 / ⌃Tab switch away (the
    /// dialog is dismissed). Everything else goes to the dialog.
    static func handleKeyUnderPageDialog(_ event: NSEvent, in wc: BrowserWindowController) -> Bool {
        let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])
        // By character, like the menu (⌘Z on AZERTY is key code 13); the
        // QWERTY key only on non-Latin layouts.
        var key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if !key.isEmpty, !key.unicodeScalars.allSatisfy(\.isASCII) { key = event.keyCode == 13 ? "w" : key }
        if mods == .command, key == "w" { wc.closeTab(nil); return true }
        if mods == .command, TabNavigation.digit(forKeyCode: event.keyCode) != nil { return handleTabKey(event, in: wc) }
        if event.keyCode == 48, mods == .control || mods == [.control, .shift] { return handleTabKey(event, in: wc) }
        return false
    }

    /// True if `event` was a tab-switching shortcut and was handled.
    static func handleTabKey(_ event: NSEvent, in wc: BrowserWindowController) -> Bool {
        let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if mods == .command, let digit = TabNavigation.digit(forKeyCode: event.keyCode) {
            wc.selectTab(digit: digit); return true
        }
        if event.keyCode == 48 /* Tab */, mods == .control || mods == [.control, .shift] {
            wc.selectTab(offset: mods.contains(.shift) ? -1 : 1); return true
        }
        // ⌘F, ⌘G, ⇧⌘G: handled here, before the web view, so the page never
        // gets a keydown telling it you opened find or stepped through it.
        // (Through the menu alone, WKWebView would deliver it to the page first.)
        // Layout-aware like the menu; on non-Latin layouts (Russian, Greek,
        // Hebrew) AppKit falls back to the QWERTY key, so do we.
        var key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if !key.isEmpty, !key.unicodeScalars.allSatisfy(\.isASCII) {
            key = event.keyCode == 3 ? "f" : event.keyCode == 5 ? "g" : event.keyCode == 2 ? "d" : event.keyCode == 11 ? "b" : key
        }
        // ⌘+ / ⌘− / ⌘0 too: the page can't block zooming or see the keys.
        if let z = ZoomKey.match(characters: event.charactersIgnoringModifiers, keyCode: event.keyCode,
                                 command: mods.contains(.command), shift: mods.contains(.shift),
                                 other: mods.contains(.control) || mods.contains(.option)) {
            wc.zoom(z); return true
        }
        // ⌘D the same way: a page can't swallow it or learn you bookmarked it.
        if key == "d", mods == .command { wc.bookmarkPage(nil); return true }
        // ⇧⌘B (bookmarks bar) too: a page can't keep the bar from toggling.
        // Held down, it toggles once (not every window flickering per repeat).
        if key == "b", mods == [.command, .shift] { if !event.isARepeat { wc.toggleBookmarksBar(nil) }; return true }
        if key == "f", mods == .command { wc.showFind(nil); return true }
        // ⌥⌘R and ⌘. too: a page can't swallow Reload From Origin or Stop
        // (a frozen one would hold them). ⌘. only while a page loads and no
        // sheet is up; otherwise it stays Cancel for text fields and sheets.
        if (key == "r" || event.keyCode == 15), mods == [.command, .option] { wc.reloadFromOrigin(nil); return true }
        if (key == "." || event.keyCode == 47), mods == .command, wc.canStopLoading { wc.stopLoading(nil); return true }
        if key == "g", mods == .command || mods == [.command, .shift] {
            mods.contains(.shift) ? wc.findPrevious(nil) : wc.findNext(nil); return true
        }
        return false
    }

    /// ⌘,
    @objc func showSettings(_ sender: Any?) { SettingsWindowController.shared.show() }

    @objc func newWindow(_ sender: Any?) { show(BrowserWindowController(initialURL: nil)) }

    /// ⇧⌘N: a window with its own in-memory cookies and site data.
    @objc func newPrivateWindow(_ sender: Any?) { show(BrowserWindowController(initialURL: nil, mode: .private)) }

    func show(_ wc: BrowserWindowController) {
        // Closed windows are released, with their in-memory closed-tab history.
        wc.onClose = { [weak self] closed in
            self?.windows.removeAll { $0 === closed }
            // Search Tabs listing it drops it (and its closed tabs) now that it's gone.
            NotificationCenter.default.post(name: .browserTabsChanged, object: closed)
        }
        windows.append(wc)
        wc.showWindow(nil)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

enum MainMenu {
    static func build() -> NSMenu {
        let main = NSMenu()

        let appItem = NSMenuItem(); main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About zerosoft browser", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Settings…", action: #selector(AppDelegate.showSettings(_:)), keyEquivalent: ",")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide zerosoft browser", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
            .keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit zerosoft browser", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        let fileItem = NSMenuItem(); main.addItem(fileItem)
        let file = NSMenu(title: "File")
        file.addItem(withTitle: "New Window", action: #selector(AppDelegate.newWindow(_:)), keyEquivalent: "n")
        file.addItem(withTitle: "New Private Window", action: #selector(AppDelegate.newPrivateWindow(_:)), keyEquivalent: "N")
        file.addItem(withTitle: "New Tab", action: #selector(BrowserWindowController.newTab(_:)), keyEquivalent: "t")
        // ⌘O, as in Safari: a saved page, PDF, text or image from disk (OpenFile.swift).
        file.addItem(withTitle: "Open File…", action: #selector(BrowserWindowController.openFile(_:)), keyEquivalent: "o")
        file.addItem(withTitle: "Open Location…",action: #selector(BrowserWindowController.focusAddressBar(_:)), keyEquivalent: "l")
        file.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "W")
        file.addItem(withTitle: "Close Tab", action: #selector(BrowserWindowController.closeTab(_:)), keyEquivalent: "w")
        // ⌥⌘W, as in Safari.
        file.addItem(withTitle: "Close Other Tabs", action: #selector(BrowserWindowController.closeOtherTabs(_:)), keyEquivalent: "w")
            .keyEquivalentModifierMask = [.command, .option]
        file.addItem(withTitle: "Reopen Closed Tab", action: #selector(BrowserWindowController.reopenClosedTab(_:)), keyEquivalent: "T")
        file.addItem(.separator())
        // ⌘S, as in Safari and Chrome: Web Archive or Page Source (PageSaving.swift).
        file.addItem(withTitle: "Save As…", action: #selector(BrowserWindowController.savePageAs(_:)), keyEquivalent: "s")
        file.addItem(withTitle: "Export as PDF…", action: #selector(BrowserWindowController.exportPDF(_:)), keyEquivalent: "")
        file.addItem(.separator())
        // As in Safari: the system's share menu, for a link without tracking (PageSharing.swift).
        file.addItem(withTitle: "Share…", action: #selector(BrowserWindowController.sharePage(_:)), keyEquivalent: "")
        file.addItem(.separator())
        file.addItem(withTitle: "Print…", action: #selector(BrowserWindowController.printPage(_:)), keyEquivalent: "p")
        fileItem.submenu = file

        let editItem = NSMenuItem(); main.addItem(editItem)
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        // ⌥⇧⌘V, as in Safari: pastes text without its formatting.
        edit.addItem(withTitle: "Paste and Match Style", action: #selector(NSTextView.pasteAsPlainText(_:)), keyEquivalent: "V")
            .keyEquivalentModifierMask = [.command, .option, .shift]
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(.separator())
        let findItem = edit.addItem(withTitle: "Find", action: nil, keyEquivalent: "")
        let find = NSMenu(title: "Find")
        find.addItem(withTitle: "Find…", action: #selector(BrowserWindowController.showFind(_:)), keyEquivalent: "f")
        find.addItem(withTitle: "Find Next", action: #selector(BrowserWindowController.findNext(_:)), keyEquivalent: "g")
        find.addItem(withTitle: "Find Previous", action: #selector(BrowserWindowController.findPrevious(_:)), keyEquivalent: "G")
        findItem.submenu = find
        editItem.submenu = edit

        let viewItem = NSMenuItem(); main.addItem(viewItem)
        let view = NSMenu(title: "View")
        view.addItem(withTitle: "Stop", action: #selector(BrowserWindowController.stopLoading(_:)), keyEquivalent: ".")
        view.addItem(withTitle: "Reload", action: #selector(BrowserWindowController.reload(_:)), keyEquivalent: "r")
        // ⌥⌘R, as in Safari: reloads without the cache (same form question).
        view.addItem(withTitle: "Reload Page From Origin", action: #selector(BrowserWindowController.reloadFromOrigin(_:)), keyEquivalent: "r")
            .keyEquivalentModifierMask = [.command, .option]
        // Safari's Reload Without Content Blockers: once, for a page that breaks.
        view.addItem(withTitle: "Reload Without Blocking", action: #selector(BrowserWindowController.reloadWithoutBlocking(_:)), keyEquivalent: "")
        // ⇧⌘R, as in Safari: the article alone (ReaderMode.swift).
        view.addItem(withTitle: "Show Reader", action: #selector(BrowserWindowController.toggleReader(_:)), keyEquivalent: "R")
        // Theme and font of Reader, as in Safari's "Aa" menu (also the button by the Reader button).
        let readerLook = NSMenu(title: "Reader Appearance")
        for i in BrowserWindowController.readerAppearanceItems() { readerLook.addItem(i) }
        view.addItem(withTitle: "Reader Appearance", action: nil, keyEquivalent: "").submenu = readerLook
        // As in Safari 18: click items away, per site (HiddenItemsUI.swift).
        view.addItem(withTitle: "Hide Distracting Items…", action: #selector(BrowserWindowController.toggleHidingItems(_:)), keyEquivalent: "")
        view.addItem(withTitle: "Show Hidden Items", action: #selector(BrowserWindowController.showHiddenItems(_:)), keyEquivalent: "")
        view.addItem(withTitle: "Toggle Agent", action: #selector(BrowserWindowController.toggleAgent(_:)), keyEquivalent: "e")
        let downloads = view.addItem(withTitle: "Show Downloads", action: #selector(BrowserWindowController.showDownloads(_:)), keyEquivalent: "l")
        downloads.keyEquivalentModifierMask = [.command, .option]
        view.addItem(withTitle: "Show Bookmarks Bar", action: #selector(BrowserWindowController.toggleBookmarksBar(_:)), keyEquivalent: "B")
        // ⌘/, as in Safari: the bubble that says where a hovered link goes (LinkStatusUI.swift).
        view.addItem(withTitle: "Hide Status Bar", action: #selector(BrowserWindowController.toggleStatusBar(_:)), keyEquivalent: "/")
        // As in Chrome: the tabs in a column on the left (VerticalTabs.swift).
        view.addItem(withTitle: "Show Tabs Vertically", action: #selector(BrowserWindowController.toggleVerticalTabs(_:)), keyEquivalent: "")
        // ⌃⌘S, Finder's and Mail's Show/Hide Sidebar: the column down to letters.
        view.addItem(withTitle: "Collapse Tab Column", action: #selector(BrowserWindowController.toggleTabColumnCollapsed(_:)), keyEquivalent: "s")
            .keyEquivalentModifierMask = [.command, .control]
        view.addItem(.separator())
        view.addItem(withTitle: "Actual Size", action: #selector(BrowserWindowController.actualSize(_:)), keyEquivalent: "0")
        view.addItem(withTitle: "Zoom In", action: #selector(BrowserWindowController.zoomIn(_:)), keyEquivalent: "+")
        view.addItem(withTitle: "Zoom Out", action: #selector(BrowserWindowController.zoomOut(_:)), keyEquivalent: "-")
        view.addItem(.separator())
        view.addItem(withTitle: "Sleep Background Tabs", action: #selector(BrowserWindowController.suspendBackgroundTabsNow(_:)), keyEquivalent: "")
        view.addItem(.separator())
        view.addItem(withTitle: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
            .keyEquivalentModifierMask = [.command, .control]
        // The page's main video in a floating window, or back (PictureInPictureUI.swift).
        view.addItem(withTitle: "Picture in Picture", action: #selector(BrowserWindowController.togglePictureInPicture(_:)), keyEquivalent: "")
        viewItem.submenu = view

        // Back/Forward live here, like Safari.
        let historyItem = NSMenuItem(); main.addItem(historyItem)
        historyItem.submenu = HistoryMenu.shared.build()

        let bookmarksItem = NSMenuItem(); main.addItem(bookmarksItem)
        bookmarksItem.submenu = BookmarksMenu.shared.build()

        let windowItem = NSMenuItem(); main.addItem(windowItem)
        let win = NSMenu(title: "Window")
        win.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        win.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        win.addItem(.separator())
        // ⇧⌘A, as in Chrome: find a tab by its title or address, in every window.
        win.addItem(withTitle: "Search Tabs…", action: #selector(BrowserWindowController.searchTabs(_:)), keyEquivalent: "A")
        win.addItem(withTitle: "Show Previous Tab", action: #selector(BrowserWindowController.selectPreviousTab(_:)), keyEquivalent: "{")
        win.addItem(withTitle: "Show Next Tab", action: #selector(BrowserWindowController.selectNextTab(_:)), keyEquivalent: "}")
        // ⌃⇧PageUp / ⌃⇧PageDown, as in Chrome and Firefox (fn⌃⇧↑ / ↓ on a laptop).
        func functionKey(_ k: Int) -> String { String(Character(UnicodeScalar(UInt16(k))!)) }
        win.addItem(withTitle: "Move Tab Left", action: #selector(BrowserWindowController.moveTabLeft(_:)),
                    keyEquivalent: functionKey(NSPageUpFunctionKey)).keyEquivalentModifierMask = [.control, .shift]
        win.addItem(withTitle: "Move Tab Right", action: #selector(BrowserWindowController.moveTabRight(_:)),
                    keyEquivalent: functionKey(NSPageDownFunctionKey)).keyEquivalentModifierMask = [.control, .shift]
        // As in Safari: every normal window's tabs into this one.
        win.addItem(withTitle: "Merge All Windows", action: #selector(BrowserWindowController.mergeAllWindows(_:)), keyEquivalent: "")
        win.addItem(.separator())
        win.addItem(withTitle: "Bring All to Front", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        windowItem.submenu = win
        NSApp.windowsMenu = win

        return main
    }
}
