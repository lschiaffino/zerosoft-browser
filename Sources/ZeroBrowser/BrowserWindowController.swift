import AppKit
import BrowserCore
import WebKit

final class BrowserWindowController: NSWindowController, NSWindowDelegate, NSTextFieldDelegate, WKNavigationDelegate, WKUIDelegate {
    private(set) var tabs: [Tab] = []
    private(set) var current: Tab?

    /// Normal or private (⇧⌘N). A private window's data store is in memory
    /// and its own: not shared with normal windows or other private windows.
    let mode: BrowsingMode
    var isPrivate: Bool { mode.isPrivate }
    /// Normal browsing profile, or this private window's own. The agent
    /// profile (v1) gets its own store.
    let dataStore: WKWebsiteDataStore
    /// Private windows: per-site zoom, copied from the shared settings when
    /// the window opened; changes stay here and go with the window.
    var privateZoom: SiteZoom?
    /// HTTP, pop-up and download exceptions: the shared set, or this private
    /// window's own (see `SiteExceptions.forPrivateWindow`).
    let exceptions: SiteExceptionStore
    /// "Private" at the end of the tab row of a private window.
    private let privateBadge = NSTextField(labelWithString: "")
    /// Test aid (--private-test).
    var privateBadgeVisibleForTest: Bool {
        let badge = tabAxis == .vertical ? tabColumnPrivateBadge : privateBadge
        return !badge.isHidden && badge.window != nil && (tabAxis == .horizontal || !tabColumn.isHidden)
    }

    let backButton = BrowserWindowController.iconButton("chevron.left", "Back")
    private let forwardButton = BrowserWindowController.iconButton("chevron.right", "Forward")
    private let reloadButton = BrowserWindowController.iconButton("arrow.clockwise", "Reload")
    /// Test aid (--hang-test): the toolbar's reload/stop button as sender.
    var reloadButtonForTest: NSButton { reloadButton }
    private let agentButton = BrowserWindowController.iconButton("sparkles", "Agent (⌘E)")
    /// Shown once there is a download; opens the downloads list (⌥⌘L).
    private let downloadsButton = BrowserWindowController.iconButton("arrow.down.circle", "Downloads (⌥⌘L)")
    /// Shown when the page had pop-ups blocked (or its site is allowed); menu in Popups.swift.
    let popupButton = BrowserWindowController.iconButton("macwindow.badge.plus", "Pop-up blocked")
    /// Allowed popups in this window, all tabs together (see PopupBurst).
    var popupBurst = PopupBurst()
    private var downloadsPopover: NSPopover?
    private var downloadsObserver: NSObjectProtocol?
    private var audioObserverToken: NSObjectProtocol?
    deinit {
        if let downloadsObserver { NotificationCenter.default.removeObserver(downloadsObserver) }
        if let audioObserverToken { NotificationCenter.default.removeObserver(audioObserverToken) }
        if let bookmarksObserver { NotificationCenter.default.removeObserver(bookmarksObserver) }
        for o in sheetObservers { NotificationCenter.default.removeObserver(o) }
        if let zoomObserver { NotificationCenter.default.removeObserver(zoomObserver) }
        if let tabLayoutObserver { NotificationCenter.default.removeObserver(tabLayoutObserver) }
        if let tabWidthObserver { NotificationCenter.default.removeObserver(tabWidthObserver) }
    }
    /// Test aid (--private-test).
    var downloadsButtonVisibleForTest: Bool { !downloadsButton.isHidden }
    /// Test aid (in-app screenshots): the open downloads popover and its button.
    var downloadsForCapture: (NSView, NSView)? {
        guard let p = downloadsPopover, p.isShown, let v = p.contentViewController?.view else { return nil }
        return (v, downloadsButton)
    }
    private let addressField = NSTextField()
    /// Star at the end of the address bar: filled when this page is bookmarked (⌘D).
    let bookmarkButton = BrowserWindowController.iconButton("star", "Bookmark This Page (⌘D)")
    private var bookmarkPopover: BookmarkPopover?
    /// Share (File ▸ Share…) by the star, on web pages (PageSharing.swift).
    let shareButton = BrowserWindowController.iconButton("square.and.arrow.up", "Share")
    /// Test aid (--share-test): the items File ▸ Share… hands the picker; true keeps the picker from showing.
    var sharePickerForTest: (([Any]) -> Bool)?
    /// Test aid (--openfile-test): stands in for File ▸ Open File…'s panel (the file chosen, or nil for Cancel).
    var openFilePanelForTest: (() -> URL?)?
    /// Where the share menu opens when the button isn't in the toolbar.
    var addressBarForShare: NSView { addressField }
    /// Reader (⇧⌘R) in the address bar, only on pages that read like an article.
    let readerButton = BrowserWindowController.iconButton("doc.plaintext", "Show Reader (⇧⌘R)")
    /// "Aa": Reader's theme and font, shown while Reader is up.
    let readerStyleButton = BrowserWindowController.iconButton("textformat.size", "Reader Appearance")
    /// The window's reader page, made the first time Reader opens (ReaderMode.swift).
    var readerViewStorage: ReaderView?
    /// Test aid (--reader-test): what Reader opened (nil: refused), with its input and time in ms.
    var readerOpenedForTest: ((ReaderArticle?, (ReaderInput, Double)?) -> Void)?
    /// Test aid (--pip-test): what View ▸ Picture in Picture did.
    var onPictureInPictureForTest: ((PictureInPicture.Outcome) -> Void)?
    /// "125%" before the star when the page isn't at 100%; click for 100%.
    let zoomButton = NSButton(title: "", target: nil, action: nil)
    private var zoomObserver: NSObjectProtocol?
    private var bookmarksObserver: NSObjectProtocol?
    /// Test aid (in-app screenshots, --bookmark-test): the open popover.
    var bookmarkPopoverForTest: BookmarkPopover? { bookmarkPopover?.popover.isShown == true ? bookmarkPopover : nil }
    var bookmarkForCapture: (NSView, NSView)? {
        guard let v = bookmarkPopoverForTest?.popover.contentViewController?.view else { return nil }
        return (v, bookmarkButton)
    }
    /// Lock / "Not Secure" at the start of the address bar; opens site info.
    private let securityButton = NSButton(title: "", target: nil, action: nil)
    private var siteInfoPopover: NSPopover?
    /// Test aid: the "Clear cookies and site data" question on screen.
    var siteDataAlertForTest: NSAlert?
    /// Test aid (in-app screenshots): the open popover's view and its button.
    var siteInfoForCapture: (NSView, NSView)? {
        guard let p = siteInfoPopover, p.isShown, let v = p.contentViewController?.view else { return nil }
        return (v, securityButton)
    }
    /// Camera / microphone in use by the current tab (CaptureIndicator.swift).
    let captureButton = NSButton(title: "", target: nil, action: nil)
    /// Speaker for the current tab: playing or muted (TabAudioUI.swift).
    let audioButton = AudioButton(title: "", target: nil, action: nil)
    let shieldLabel = NSTextField(labelWithString: "")
    /// Bookmarks bar under the toolbar (⇧⌘B, BookmarksBarView.swift).
    let bookmarksBar = BookmarksBarView()
    private var bookmarksBarHeight: NSLayoutConstraint?
    private var bookmarksBarObserver: NSObjectProtocol?
    /// A sheet on this window coming and going: the share button greys out under it.
    private var sheetObservers: [NSObjectProtocol] = []
    let tabStrip = NSStackView()
    /// This window's tab groups (TabGroupsUI.swift), by id: name and color.
    var tabGroups: [UUID: SessionSnapshot.GroupEntry] = [:]
    /// While a tab is dragged: the group it had when the drag began (it
    /// stays in it only next to that group's tabs).
    var draggedTabStartGroup: (tab: Tab, group: UUID?)?
    /// Test aid (--tabgroups-test): the Name This Group sheet while it's up.
    var askingGroupNameForTest: NSAlert?
    /// Holds the strip across the top and scrolls it sideways when its
    /// tabs, at their minimum width, don't fit (TabStripScroller.swift).
    let tabStripScroll = TabStripScrollView()
    let tabStripDoc = NSView()
    /// View ▸ Show Tabs Vertically (VerticalTabs.swift): which way the tabs
    /// run, the left column that holds them then, and what moves between
    /// the two layouts.
    var tabAxis: TabStripAxis = .horizontal
    let tabColumn = NSView()
    let tabColumnScroll = TabColumnScrollView()
    let tabColumnDoc = FlippedView()
    let tabColumnPrivateBadge = NSTextField(labelWithString: "")
    var tabRow: NSStackView?
    var toolbarStack: NSStackView?
    var tabRowHeight: NSLayoutConstraint?
    var toolbarTop: NSLayoutConstraint?
    var horizontalOnly: [NSLayoutConstraint] = []
    var verticalOnly: [NSLayoutConstraint] = []
    var tabLayoutObserver: NSObjectProtocol?
    var tabWidthObserver: NSObjectProtocol?
    var tabColumnWidthConstraint: NSLayoutConstraint?
    let tabColumnHandle = TabColumnResizeHandle()
    /// Collapsed to letters (View ▸ Collapse Tab Column): how the rows and
    /// the column's foot are drawn now.
    var tabColumnCompact = false
    let tabColumnFoot = NSStackView()
    let tabColumnNewTab = NSButton()
    let tabColumnCollapseButton = NSButton()
    var tabColumnFootHeight: NSLayoutConstraint?
    var tabColumnBadgeFull: NSAttributedString?
    /// The tab the column last scrolled to.
    weak var revealedTab: Tab?
    /// Where the tab in front was when last scrolled into view in the top
    /// strip: moved (Move Tab Right, pinned, tabs closed before it), it is
    /// scrolled to again.
    var revealedIndex = -1
    let webContainer = NSView()
    private let split = NSSplitView()
    let sidebar = AgentSidebar()
    private var address = AddressBarState()
    var addressBarText: String { addressField.stringValue }
    /// Test aid (--history-test): drives the real field and its delegate.
    var addressFieldForTest: NSTextField { addressField }
    /// History suggestions under the address bar (local only).
    let suggestions = SuggestionsPopup()
    /// What the user typed, without the inline completion after it.
    private(set) var typedPrefix = ""
    private var closedTabs = ClosedTabStack<Tab.Closed>()
    func pushClosedTab(_ entry: Tab.Closed) { closedTabs.push(entry) }
    /// This window closes because its last tab was closed (⌘W, the page):
    /// it reopens with that tab.
    private(set) var closedLastTab = false
    /// How many closed tabs ⌘⇧T can bring back.
    var reopenableLimit: Int { closedTabs.limit }
    /// Search Tabs (⇧⌘A) over this window, made the first time (TabSearchOverlay.swift).
    var tabSearch: TabSearchOverlay?
    /// This window's closed tabs, oldest first (Search Tabs lists them).
    var closedTabEntries: [Tab.Closed] { closedTabs.entries }
    /// Search Tabs: brings back one chosen closed tab in its place, history included.
    @discardableResult func reopenClosedTab(id: UUID) -> Tab? {
        guard let i = closedTabs.entries.firstIndex(where: { $0.id == id }), let closed = closedTabs.remove(at: i) else { return nil }
        let tab = makeTab(selecting: false, at: closed.index, restoring: closed)
        select(tab)
        return tab
    }
    /// Recently Closed ▸ Reopen All Tabs: every closed tab of this window back
    /// in its place, history included; the one closed last in front, the
    /// others asleep until chosen. Returns how many came back.
    @discardableResult func reopenAllClosedTabs() -> Int {
        let all = closedTabs.popAll()
        var newest: Tab?
        for closed in all {
            let tab = makeTab(selecting: false, at: closed.index, restoring: closed)
            if newest == nil { newest = tab }
        }
        if let newest { select(newest) }
        return all.count
    }
    /// "Close N tabs?" while it is up (tests).
    var closeTabsAlert: NSAlert?
    /// Find in page (⌘F): bar under the toolbar, native highlights over the page.
    let findBar = FindBar()
    let findOverlay = FindOverlay()
    /// Where the link under the pointer goes (LinkStatusUI.swift).
    let linkStatus = LinkStatusBubble()
    var linkStatusHideWork: DispatchWorkItem?
    /// The last link described, so moves over it don't rebuild the text.
    var linkStatusLast: (url: URL, label: String?, keys: LinkStatus.Keys, pinnedAt: URL?, line: LinkStatus.Line)?
    var linkStatusSize: NSSize?
    var linkStatusExpandWork: DispatchWorkItem?
    var linkStatusPointer: NSPoint?
    /// Tests: the pointer position (webContainer coordinates) to place the
    /// bubble against, and a call each time it's placed.
    var hoverPointForTest: NSPoint?
    var linkStatusShownForTest: ((LinkStatusBubble) -> Void)?
    private var findBarHeight: NSLayoutConstraint?
    private(set) var find = FindSession()
    /// Bumped on every search so a late answer for an older query is ignored.
    private var findGeneration = 0
    var isFindOpen: Bool { !findBar.isHidden }
    /// The page's alert/confirm/prompt or file chooser on screen (PageDialogs.swift).
    var pageDialog: PageDialogState?
    /// "site is full screen · Press Esc to exit", over WebKit's full-screen window.
    let fullscreenNotice = FullscreenNotice()
    /// Print sheets a page opened with window.print(), by operation: the
    /// tab and the answer the page waits for (see PagePrinting).
    var pagePrintsWaiting: [ObjectIdentifier: (tab: Tab?, done: () -> Void)] = [:]
    /// Test aid (--print-test): the next window.print() saves a PDF here
    /// with no panel (the sheet's Print is greyed out with no printer).
    var pagePrintToFileForTest: URL?
    /// --linktracking-test: sees each page context menu before it shows,
    /// and gets the copied link on its own pasteboard (not the user's).
    var contextMenuForTest: ((NSMenu) -> Void)?
    var copyPasteboardForTest: NSPasteboard?
    /// The user gesture the last ⌘-click / middle click into a tab used (one tab per real click).
    weak var lastModifierGesture: AnyObject?
    /// Over the current tab when its page crashed and wasn't reloaded.
    let crashPanel = CrashPanel()
    /// Over the top of the current tab while its page isn't responding.
    let unresponsiveBar = UnresponsiveBar()
    /// Over the top of the current tab when its site's name imitates a
    /// well-known one ("Did you mean paypal.com?").
    let lookalikeBar = LookalikeBar()
    /// Lookalike hosts the user chose to ignore in this window (memory only).
    var ignoredLookalikes: Set<String> = []
    /// The current web view's top edge at the container's top (inactive
    /// while the lookalike bar pushes the page down under it).
    var webTopConstraint: NSLayoutConstraint?
    /// Test aid (--lookalike-test): "Go to …" reports its address here
    /// instead of loading the real site.
    var openRealSiteForTest: ((URL) -> Void)?

    /// `restoring`: a window from the saved session; its tabs come back asleep
    /// and only the selected one loads.
    /// `adopting`: a live tab moved here from another normal window (Move
    /// Tab to New Window); its page keeps running.
    /// `reopening`: a window closed this session (⇧⌘T); its tabs come back
    /// asleep with their history and only the one in front loads.
    init(initialURL: URL?, initialHTML: String? = nil, restoring: SessionSnapshot.Window? = nil,
         mode: BrowsingMode = .normal, adopting: Tab? = nil, reopening: ClosedWindow? = nil) {
        self.mode = mode
        dataStore = mode.keepsWebsiteData ? .default() : .nonPersistent()
        if mode.zoomMemory == .windowCopy { privateZoom = ZoomManager.shared.zoom }
        exceptions = mode.isPrivate ? .privateCopy() : .shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.minSize = NSSize(width: 640, height: 420)
        window.center()
        // macOS window restoration would write its state (title included)
        // under ~/Library/Saved Application State: never for a private window.
        if mode.isPrivate { window.isRestorable = false }
        super.init(window: window)
        window.delegate = self
        buildUI()
        NotificationCenter.default.addObserver(forName: SiteInfo.exceptionsChanged, object: nil, queue: .main) { [weak self] _ in
            self?.syncChrome()
        }
        sidebar.provider = { [weak self] in self?.current }
        audioObserverToken = NotificationCenter.default.addObserver(forName: .tabAudioChanged, object: nil, queue: .main) { [weak self] _ in
            self?.syncAudioButton()
        }
        suggestions.onPick = { [weak self] row in self?.pick(row) }
        if let adopting {
            adopt(adopting)
        } else if let reopening, !reopening.tabs.isEmpty {
            reopening.tabs.forEach { makeTab(selecting: false, restoring: $0) }
            // Its groups come back as they were, collapsed ones too (each tab reopened its group open).
            for g in reopening.tabs.compactMap(\.group) where g.info.collapsed { tabGroups[g.id]?.collapsed = true }
            restoreClosedTabs(reopening.closedTabs)
            select(tabs[ClosedWindows.selected(reopening.selected, count: tabs.count)])
        } else if let restoring, !restoring.tabs.isEmpty {
            // The file's groups (already checked by SessionSnapshot.decode), each a new id.
            let ids = (restoring.groups ?? []).map { g -> UUID in
                let id = UUID()
                tabGroups[id] = g
                return id
            }
            for (i, entry) in restoring.tabs.enumerated() {
                let tab = makeTab(selecting: false, restoring: Tab.Closed(index: i, url: URL(string: entry.url), title: entry.title, state: nil,
                                                                          pinned: entry.pinned == true))
                tab.groupID = entry.group.flatMap { ids.indices.contains($0) ? ids[$0] : nil }
            }
            select(tabs[min(max(0, restoring.selected), tabs.count - 1)])
        } else if let initialHTML { addTab(html: initialHTML) } else { addTab(url: initialURL) }
    }

    /// This window for the session file.
    func sessionWindow() -> SessionSnapshot.Window {
        let selected = tabs.firstIndex { $0 === current } ?? 0
        // Groups by first appearance; the snapshot drops any no kept tab uses.
        var order: [UUID] = []
        for t in tabs { if let g = t.groupID, tabGroups[g] != nil, !order.contains(g) { order.append(g) } }
        // A POST result reloaded as a GET could repeat an action: not kept.
        return SessionSnapshot.window(tabs: tabs.map { ($0.showsStartPage || $0.lastNavigationWasPost ? nil : $0.url, $0.title, $0.isPinned,
                                                        $0.groupID.flatMap { order.firstIndex(of: $0) }) },
                                      selected: selected, groups: order.compactMap { tabGroups[$0] })
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: UI

    static func iconButton(_ symbol: String, _ tip: String) -> NSButton {
        let b = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: tip)!, target: nil, action: nil)
        b.bezelStyle = .texturedRounded
        b.isBordered = false
        b.toolTip = tip
        b.setContentHuggingPriority(.required, for: .horizontal)
        return b
    }

    private func buildUI() {
        guard let content = window?.contentView else { return }

        backButton.target = self; backButton.action = #selector(goBack(_:))
        forwardButton.target = self; forwardButton.action = #selector(goForward(_:))
        reloadButton.target = self; reloadButton.action = #selector(reload(_:))
        agentButton.target = self; agentButton.action = #selector(toggleAgent(_:))
        downloadsButton.target = self; downloadsButton.action = #selector(showDownloads(_:))
        popupButton.target = self; popupButton.action = #selector(showPopupMenu(_:))
        popupButton.isHidden = true
        bookmarkButton.target = self; bookmarkButton.action = #selector(bookmarkPage(_:))
        bookmarkButton.isHidden = true
        shareButton.target = self; shareButton.action = #selector(sharePage(_:))
        shareButton.isHidden = true
        readerButton.target = self; readerButton.action = #selector(toggleReader(_:))
        readerButton.isHidden = true
        readerStyleButton.target = self; readerStyleButton.action = #selector(showReaderAppearanceMenu(_:))
        readerStyleButton.setAccessibilityLabel("Reader Appearance")
        readerStyleButton.isHidden = true
        bookmarksObserver = NotificationCenter.default.addObserver(forName: BookmarkManager.didChange, object: nil, queue: .main) { [weak self] _ in
            self?.syncBookmarkButton()
            if self?.bookmarksBar.isHidden == false { self?.bookmarksBar.reload() }
        }
        // After the sheet is attached / detached (attachedSheet is still the
        // old value while the notification is posted).
        sheetObservers = [NSWindow.willBeginSheetNotification, NSWindow.didEndSheetNotification].map {
            NotificationCenter.default.addObserver(forName: $0, object: window, queue: .main) { [weak self] _ in
                DispatchQueue.main.async { self?.syncShareButton() }
            }
        }
        bookmarksBarObserver = NotificationCenter.default.addObserver(forName: BookmarksBarSetting.didChange, object: nil, queue: .main) { [weak self] _ in
            self?.syncBookmarksBar()
        }
        bookmarksBar.onOpen = { [weak self] b, background in
            guard let self, let url = URL(string: b.url) else { return }
            if background { self.openInBackgroundTab(url) } else { self.open(url, typed: true) }
        }
        zoomButton.bezelStyle = .texturedRounded
        zoomButton.isBordered = false
        zoomButton.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        zoomButton.contentTintColor = .secondaryLabelColor
        zoomButton.target = self; zoomButton.action = #selector(actualSize(_:))
        zoomButton.setContentHuggingPriority(.required, for: .horizontal)
        zoomButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        zoomButton.isHidden = true
        zoomObserver = NotificationCenter.default.addObserver(forName: ZoomManager.didChange, object: nil, queue: .main) { [weak self] _ in
            self?.zoomChanged()
        }
        downloadsButton.isHidden = DownloadManager.shared.items(for: exceptions).isEmpty
        downloadsObserver = NotificationCenter.default.addObserver(forName: DownloadManager.didChange, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.downloadsButton.isHidden = DownloadManager.shared.items(for: self.exceptions).isEmpty
        }

        securityButton.bezelStyle = .texturedRounded
        securityButton.isBordered = false
        securityButton.font = .systemFont(ofSize: 12, weight: .medium)
        securityButton.target = self; securityButton.action = #selector(showSiteInfo(_:))
        securityButton.setContentHuggingPriority(.required, for: .horizontal)
        securityButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        securityButton.isHidden = true

        captureButton.bezelStyle = .texturedRounded
        captureButton.isBordered = false
        captureButton.target = self; captureButton.action = #selector(showCaptureMenu(_:))
        captureButton.setContentHuggingPriority(.required, for: .horizontal)
        captureButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        captureButton.isHidden = true

        audioButton.bezelStyle = .texturedRounded
        audioButton.isBordered = false
        audioButton.target = self; audioButton.action = #selector(toggleMuteCurrentTab(_:))
        audioButton.controller = self
        audioButton.setContentHuggingPriority(.required, for: .horizontal)
        audioButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        audioButton.isHidden = true

        addressField.placeholderString = "Search or enter address"
        addressField.delegate = self
        addressField.bezelStyle = .roundedBezel
        addressField.font = .systemFont(ofSize: 13)
        addressField.lineBreakMode = .byTruncatingTail
        addressField.cell?.usesSingleLineMode = true

        shieldLabel.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        shieldLabel.textColor = .secondaryLabelColor
        shieldLabel.toolTip = "Built-in tracker blocking"

        let newTabButton = BrowserWindowController.iconButton("plus", "New Tab (⌘T)")
        newTabButton.target = self; newTabButton.action = #selector(newTab(_:))

        let badge = NSMutableAttributedString()
        let icon = NSTextAttachment()
        icon.image = NSImage(systemSymbolName: "eye.slash", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold))
        badge.append(NSAttributedString(attachment: icon))
        badge.append(NSAttributedString(string: " Private"))
        badge.addAttributes([.font: NSFont.systemFont(ofSize: 11, weight: .semibold),
                             .foregroundColor: NSColor.secondaryLabelColor],
                            range: NSRange(location: 0, length: badge.length))
        privateBadge.attributedStringValue = badge
        privateBadge.toolTip = "Private window: its cookies and site data are its own and are erased when it closes. "
            + "Its pages don't go to history and it isn't reopened after a quit. Bookmarks and downloaded files are kept."
        privateBadge.setAccessibilityLabel("Private window")
        privateBadge.setContentHuggingPriority(.required, for: .horizontal)
        privateBadge.setContentCompressionResistancePriority(.required, for: .horizontal)
        privateBadge.isHidden = !isPrivate
        tabColumnPrivateBadge.attributedStringValue = badge
        tabColumnBadgeFull = badge
        tabColumnPrivateBadge.toolTip = privateBadge.toolTip
        tabColumnPrivateBadge.setAccessibilityLabel("Private window")
        tabColumnPrivateBadge.isHidden = !isPrivate

        tabStrip.orientation = .horizontal
        tabStrip.spacing = 4
        tabStrip.distribution = .fillProportionally

        // The strip goes into its scroller (or the column) in syncTabLayout.
        buildTabStripScroll()
        // Links and files dropped on the tabs open in a new tab there (DropOpen.swift).
        tabStripScroll.dropController = self
        tabColumnScroll.dropController = self
        let tabRow = NSStackView(views: [tabStripScroll, newTabButton, privateBadge])
        tabRow.orientation = .horizontal
        tabRow.spacing = 6
        tabRow.edgeInsets = NSEdgeInsets(top: 0, left: 78, bottom: 0, right: 10)
        tabRow.menu = tabLayoutMenu()
        self.tabRow = tabRow

        let toolbar = NSStackView(views: [backButton, forwardButton, reloadButton, securityButton, addressField, captureButton, audioButton, readerStyleButton, readerButton, zoomButton, bookmarkButton, shareButton, popupButton, shieldLabel, downloadsButton, agentButton])
        toolbar.orientation = .horizontal
        toolbar.spacing = 8
        toolbar.edgeInsets = NSEdgeInsets(top: 0, left: 10, bottom: 0, right: 10)
        toolbarStack = toolbar
        buildTabColumn()

        split.isVertical = true
        split.dividerStyle = .thin
        split.addArrangedSubview(webContainer)
        split.addArrangedSubview(sidebar.view)
        sidebar.view.isHidden = true
        split.setHoldingPriority(.defaultLow, forSubviewAt: 0)
        split.setHoldingPriority(.defaultLow + 10, forSubviewAt: 1)

        findBar.onChange = { [weak self] text in self?.findTextChanged(text) }
        findBar.onStep = { [weak self] forward in self?.findStep(forward: forward) }
        findBar.onClose = { [weak self] in self?.closeFind() }
        findBar.isHidden = true
        findBarHeight = findBar.heightAnchor.constraint(equalToConstant: 0)

        bookmarksBarHeight = bookmarksBar.heightAnchor.constraint(equalToConstant: 0)
        for v in [tabRow, toolbar, bookmarksBar, tabColumn, findBar, split] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(v)
        }
        let line = NSBox(); line.boxType = .separator
        line.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(line)

        let rowHeight = tabRow.heightAnchor.constraint(equalToConstant: 26)
        let barTop = toolbar.topAnchor.constraint(equalTo: tabRow.bottomAnchor, constant: 6)
        tabRowHeight = rowHeight
        toolbarTop = barTop
        let columnWidth = tabColumn.widthAnchor.constraint(equalToConstant: CGFloat(VerticalTabsSetting.shownWidth))
        tabColumnWidthConstraint = columnWidth
        // The page and the find bar start at the window's left edge, or
        // right of the tab column.
        horizontalOnly = [
            findBar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            split.leadingAnchor.constraint(equalTo: content.leadingAnchor),
        ]
        verticalOnly = [
            findBar.leadingAnchor.constraint(equalTo: tabColumn.trailingAnchor),
            split.leadingAnchor.constraint(equalTo: tabColumn.trailingAnchor),
        ]
        // A window starts with its tabs at the top (`tabAxis`); syncTabLayout
        // below swaps the sets only if the tabs go to the side. Without this
        // the page had no left edge and could lay out 0 pt wide (#95).
        NSLayoutConstraint.activate(horizontalOnly)
        NSLayoutConstraint.activate([
            tabRow.topAnchor.constraint(equalTo: content.topAnchor, constant: 4),
            tabRow.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            tabRow.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            rowHeight,
            barTop,
            tabColumn.topAnchor.constraint(equalTo: bookmarksBar.bottomAnchor),
            tabColumn.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            tabColumn.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            columnWidth,
            toolbar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            toolbar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            toolbar.heightAnchor.constraint(equalToConstant: 30),
            line.topAnchor.constraint(equalTo: toolbar.bottomAnchor, constant: 6),
            line.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            bookmarksBar.topAnchor.constraint(equalTo: line.bottomAnchor),
            bookmarksBar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            bookmarksBar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            bookmarksBarHeight!,
            findBar.topAnchor.constraint(equalTo: bookmarksBar.bottomAnchor),
            findBar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            findBarHeight!,
            split.topAnchor.constraint(equalTo: findBar.bottomAnchor),
            split.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            split.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            sidebar.view.widthAnchor.constraint(greaterThanOrEqualToConstant: 300),
        ])
        syncBookmarksBar()
        tabLayoutObserver = NotificationCenter.default.addObserver(forName: VerticalTabsSetting.didChange, object: nil, queue: .main) { [weak self] _ in
            self?.syncTabLayout()
        }
        tabWidthObserver = NotificationCenter.default.addObserver(forName: VerticalTabsSetting.widthDidChange, object: nil, queue: .main) { [weak self] _ in
            self?.setTabColumnWidth(CGFloat(VerticalTabsSetting.shownWidth), collapsed: VerticalTabsSetting.isCollapsed)
        }
        syncTabLayout()
    }

    /// Shows or hides the bar to match the setting (every window follows it).
    func syncBookmarksBar() {
        let shown = BookmarksBarSetting.isShown
        bookmarksBar.isHidden = !shown
        bookmarksBarHeight?.constant = shown ? BookmarksBarView.height : 0
        if shown { bookmarksBar.reload() }
    }

    /// ⇧⌘B and View ▸ Show/Hide Bookmarks Bar.
    @objc func toggleBookmarksBar(_ sender: Any?) { BookmarksBarSetting.isShown.toggle() }

    // MARK: Tabs

    @discardableResult
    func addTab(url: URL?) -> Tab {
        let tab = makeTab()
        tab.load(url)
        if url == nil { window?.makeFirstResponder(addressField) }
        return tab
    }

    @discardableResult
    func addTab(html: String) -> Tab {
        let tab = makeTab()
        tab.load(html: html)
        return tab
    }

    @discardableResult
    func makeTab(selecting: Bool = true, at index: Int? = nil, restoring: Tab.Closed? = nil,
                 popup: WKWebViewConfiguration? = nil, openedFrom: Tab? = nil, passingThrough: Bool = false) -> Tab {
        let tab = Tab(dataStore: dataStore, isPrivate: isPrivate, restoring: restoring, popup: popup, configure: webViewDelegates)
        wire(tab)
        // Never inside the pinned block (a pinned tab: never after it).
        tabs.insert(tab, at: TabPinning.insertionIndex(requested: index, isPinned: tab.isPinned, pinned: tabs.map(\.isPinned)))
        // A reopened tab goes back into its group; any other tab opened
        // between two tabs of a group joins that one, and one a page opened
        // (`openedFrom`) joins its opener's group at that group's edge too.
        // One only passing through on its way to a new window joins none
        // (it would open a collapsed group for a tab that then leaves).
        if passingThrough {
            tab.groupID = nil
        } else if let group = restoring?.group, !tab.isPinned {
            returnToGroup(tab, group)
        } else {
            joinGroupOnArrival(tab, openedFrom: openedFrom)
        }
        if selecting { select(tab) }
        return tab
    }

    /// Every web view of this window's tabs reports to this window.
    private var webViewDelegates: (WKWebView) -> Void {
        { [weak self] wv in
            wv.navigationDelegate = self
            wv.uiDelegate = self
        }
    }

    /// The tab's callbacks into this window (strip, chrome, history, find).
    private func wire(_ tab: Tab) {
        tab.onChange = { [weak self, weak tab] in
            guard let self, let tab else { return }
            self.readerAddressChanged(tab)
            self.renderTabs()
            if tab === self.current { self.syncChrome() }
            // Titles usually arrive after the commit that recorded the visit.
            // updateTitle only touches a page already in history.
            if self.mode.recordsHistory, !tab.committedWasPost, let wv = tab.liveWebView, wv.url == tab.committedURL {
                HistoryManager.shared.updateTitle(tab.committedURL, title: wv.title)
            }
        }
        tab.onFullscreenChange = { [weak self, weak tab] in
            guard let self, let tab else { return }
            self.pageFullscreenChanged(tab)
        }
        tab.onFindRects = { [weak self, weak tab] current, others, viewportWidth, generation in
            // The page under Reader isn't searched (an old answer from it is dropped).
            guard let self, let tab, tab === self.current, !self.findsInReader, let wv = tab.liveWebView else { return }
            self.showFindRects(current, others, viewportWidth: viewportWidth, generation: generation, in: wv)
        }
    }

    /// Takes a live tab from another window (see `detach`), at `index`
    /// (the end by default). Selected by the mover once the window is on
    /// screen (a queued sheet or the hang probe needs a visible window).
    /// `group`: the group it comes in (Move Group to New Window, Merge All
    /// Windows), made here if it isn't yet.
    private func adopt(_ tab: Tab, at index: Int? = nil, group: Tab.ClosedGroup? = nil) {
        tab.retarget(webViewDelegates)
        wire(tab)
        tabs.insert(tab, at: min(max(index ?? tabs.count, 0), tabs.count))
        if let group, !tab.isPinned {
            tab.groupID = group.id
            if tabGroups[group.id] == nil { tabGroups[group.id] = group.info }
        } else {
            // A tab moved alone leaves its group in the window it left (as in
            // Chrome); here it joins one only by landing inside it.
            tab.groupID = nil
            joinGroupOnArrival(tab)
        }
        // While it moved it was in no window: every speaker recounts it.
        Tab.postAudioChanged()
    }

    /// Takes the tab out of this window with its page still running, for
    /// another window to adopt. Not the last tab, not while a sheet is up
    /// (page dialogs, permission and form questions are all sheets), not a
    /// pop-up its page is closing. Anything else this window keeps for it
    /// (find, site info, suggestions, a print in flight) ends here.
    /// `leavingEmpty`: the last tab may go too (the caller closes the window).
    func detach(_ tab: Tab, leavingEmpty: Bool = false) -> Bool {
        guard tabs.count > 1 || leavingEmpty, window?.attachedSheet == nil, !tab.closing,
              let i = tabs.firstIndex(where: { $0 === tab }) else { return false }
        tab.markActive()
        dismissPageDialog(for: tab)
        dismissResubmitQuestion(for: tab)
        endPagePrints(for: tab)
        if tab === current {
            if isFindOpen { closeFind() }
            siteInfoPopover?.close()
            suggestions.close()
        }
        tab.liveWebView?.removeFromSuperview()
        tabs.remove(at: i)
        tab.onChange = nil
        tab.onFullscreenChange = nil
        tab.onFindRects = nil
        guard tab === current else { renderTabs(); return true }
        current = nil
        if tabs.isEmpty { renderTabs(); return true }
        // As after a close: a shown tab, not one out of a collapsed group.
        let order = [min(i, tabs.count - 1), i - 1] + Array(tabs.indices)
        select(tabs[TabGroups.successor(candidates: order, hidden: hiddenTabs(noFront: true)) ?? min(i, tabs.count - 1)])
        return true
    }

    /// Whether the tab can go into `other`, a window already open (see
    /// `TabReorder.canMoveToWindow`): a window's only tab may go too. Never
    /// into a window without tabs (one closing, or closed while a menu was open).
    func canMove(_ tab: Tab, to other: BrowserWindowController) -> Bool {
        tabs.contains { $0 === tab } && other.window != nil && !other.tabs.isEmpty
            && TabReorder.canMoveToWindow(from: mode, to: other.mode, sameWindow: other === self,
                                          sheetShown: window?.attachedSheet != nil,
                                          targetSheetShown: other.window?.attachedSheet != nil, closing: tab.closing)
    }

    /// Moves a live tab into another open window (dropped on its strip, or
    /// from the tab menu), at `index` among its tabs (the end by default;
    /// kept out of or inside the pinned block as the tab is). The page keeps
    /// running, pinned and muted as it was; it becomes that window's front
    /// tab and that window comes to the front (`select: false`, for Merge
    /// All Windows: it goes in behind the tab in front). Moving a window's
    /// only tab closes the emptied window, as in Chrome.
    @discardableResult
    func move(_ tab: Tab, to other: BrowserWindowController, at index: Int? = nil, select: Bool = true,
              group: Tab.ClosedGroup? = nil) -> Bool {
        guard canMove(tab, to: other) else { NSSound.beep(); return false }
        let wasOnly = tabs.count == 1
        guard detach(tab, leavingEmpty: wasOnly) else { NSSound.beep(); return false }
        let at = TabReorder.insertionIndex(proposed: index ?? other.tabs.count, pinned: other.tabs.map(\.isPinned),
                                           isPinned: tab.isPinned)
        other.adopt(tab, at: at, group: group)
        if select {
            if other.window?.isMiniaturized == true { other.window?.deminiaturize(nil) }
            other.window?.makeKeyAndOrderFront(nil)
            other.select(tab)
            other.announcePlace(of: tab)
        } else {
            other.renderTabs()
        }
        if wasOnly { window?.close() }
        return true
    }

    /// Move Tab to New Window (tab menu), as in Safari and Chrome: the page
    /// keeps running (no reload, forms and media intact), pinned or muted
    /// as it was. Normal windows only: a private window's tabs share its
    /// own in-memory store, which another window can't take.
    func canMoveToNewWindow(_ tab: Tab) -> Bool {
        tabs.contains { $0 === tab }
            && TabReorder.canMoveToNewWindow(mode: mode, tabCount: tabs.count, sheetShown: window?.attachedSheet != nil, closing: tab.closing)
    }

    /// `tornOffAt`: a tab dragged off the strip and let go at this screen
    /// point; the new window opens there with its strip under the pointer.
    @discardableResult
    /// `select: false`: the caller selects a tab there itself, once it has
    /// moved the rest (Move Group to New Window: a sheet the selected tab
    /// brings up would stop the other moves).
    func moveToNewWindow(_ tab: Tab, tornOffAt pointer: NSPoint? = nil, select: Bool = true) -> BrowserWindowController? {
        // The app keeps every window: without it the moved tab would be lost.
        guard let app = NSApp.delegate as? AppDelegate, canMoveToNewWindow(tab) else { NSSound.beep(); return nil }
        // Measured before the tab leaves (where the first tab sits in this window).
        // (a shown one: a collapsed group's hidden tab has no place of its own)
        let strip = tabButtons.first { !$0.isHidden }.map { $0.convert($0.bounds, to: nil) } ?? tabStrip.convert(tabStrip.bounds, to: nil)
        guard detach(tab) else { NSSound.beep(); return nil }
        let wc = BrowserWindowController(initialURL: nil, mode: mode, adopting: tab)
        if let to = wc.window {
            // A real window, also from full screen (macOS would make it a tab there).
            to.tabbingMode = .disallowed
            let fullScreen = window?.styleMask.contains(.fullScreen) == true
            let size = (!fullScreen ? window?.frame.size : nil) ?? to.frame.size
            if let pointer, let src = window,
               let screen = NSScreen.screens.first(where: { NSMouseInRect(pointer, $0.frame, false) }) ?? src.screen ?? NSScreen.main {
                let v = screen.visibleFrame
                let f = TabReorder.tornOffFrame(pointerX: pointer.x, pointerY: pointer.y, size: (size.width, size.height),
                                                minSize: (to.minSize.width, to.minSize.height),
                                                stripFromTop: src.frame.height - strip.midY, stripFromLeft: strip.minX + 20,
                                                visible: (v.minX, v.minY, v.maxX, v.maxY))
                to.setFrame(NSRect(x: f.x, y: f.y, width: f.width, height: f.height), display: false)
            } else if let from = window?.frame, !fullScreen {
                to.setFrame(from, display: false)
                to.setFrameTopLeftPoint(to.cascadeTopLeft(from: NSPoint(x: from.minX, y: from.maxY)))
            }
        }
        app.show(wc)
        if select { wc.select(tab) }
        return wc
    }

    /// Carries a tab's group into a window it is about to join (see `adopt`).
    func takeGroup(_ tab: Tab, _ group: Tab.ClosedGroup) {
        guard !tab.isPinned, tabs.contains(where: { $0 === tab }) else { return }
        tab.groupID = group.id
        if tabGroups[group.id] == nil { tabGroups[group.id] = group.info }
    }

    /// Pins a tab (to the end of the pinned block) or unpins it (to the
    /// start of the other tabs).
    func setPinned(_ tab: Tab, _ pinned: Bool) {
        guard let i = tabs.firstIndex(where: { $0 === tab }), tab.isPinned != pinned else { return }
        let dest = TabPinning.destination(togglingPinOf: i, pinned: tabs.map(\.isPinned))
        tabs.remove(at: i)
        tab.isPinned = pinned
        // A pinned tab is in no group (an unpinned one joins none).
        tab.groupID = nil
        tabs.insert(tab, at: dest)
        renderTabs()
    }

    /// Moves the tab at `from` to `to` (an index in the final order), if
    /// its range allows it. The tab in front stays in front. Landing
    /// inside a group joins it; next to its own group it stays in it.
    func moveTab(at from: Int, to: Int) {
        guard let dest = TabReorder.destination(of: from, proposed: to, pinned: tabs.map(\.isPinned)), dest != from else { return }
        tabs = TabReorder.moved(tabs, from: from, to: dest)
        let tab = tabs[dest]
        // Mid-drag, the group it started in (passing through another group doesn't keep it there).
        let own = draggedTabStartGroup?.tab === tab ? draggedTabStartGroup?.group : tab.groupID
        tab.groupID = TabGroups.groupAfterMove(tabs.map(\.groupID), at: dest, own: own)
        renderTabs()
    }

    /// Moves a tab without the group rules or a render (the group actions
    /// set its group themselves). `to`: an index in the final order.
    func placeTabForGroup(from: Int, to: Int) {
        guard tabs.indices.contains(from), (0..<tabs.count).contains(to), !tabs[from].isPinned else { return }
        tabs = TabReorder.moved(tabs, from: from, to: to)
    }

    /// `fullscreenExited`: the tab in front already left page full screen
    /// (or WebKit didn't answer in time).
    func select(_ tab: Tab, fullscreenExited: Bool = false) {
        // A full-screen page goes back into this window before another tab
        // takes its place (its web view is in WebKit's window meanwhile).
        if let shown = current, shown !== tab, shown.isFullscreen, !fullscreenExited {
            shown.exitFullscreen { [weak self, weak tab] in
                guard let self, let tab, self.tabs.contains(where: { $0 === tab }) else { return }
                self.select(tab, fullscreenExited: true)
            }
            return
        }
        // A dialog belongs to the tab that opened it: never left over another page.
        if let dialog = pageDialog, dialog.tab !== tab { dismissPageDialog() }
        // So does "send this form again?": answered "don't send" if its tab
        // goes to the background (Send Again would re-post a hidden page).
        if let shown = current, shown !== tab { dismissResubmitQuestion(for: shown) }
        // Switching away ends a run of link tabs: the next starts right after its opener.
        if let shown = current, shown !== tab { shown.lastLinkTab = nil }
        siteInfoPopover?.close()
        suggestions.close()
        hideLinkStatus() // it named a link of the tab that was in front
        tabSearch?.close() // what it lists is stale once another tab is in front
        switchTabItems = nil // so are the address bar's "Switch to Tab" rows
        switchTabs = [:]
        if isFindOpen, current !== tab { findCall("return zsFind.stop();") }
        current?.liveWebView?.removeFromSuperview()
        current?.markActive()
        let switched = current !== tab
        current = tab
        // Shown now: its next dialog may be shown, so nothing waits behind it.
        tab.flushSuppressedDialogs()
        tab.markActive()
        let wv = tab.webView // resumes a suspended tab
        ZoomManager.shared.apply(to: tab) // its site's zoom may have changed meanwhile
        wv.translatesAutoresizingMaskIntoConstraints = false
        webContainer.addSubview(wv)
        // Swapped for the lookalike bar's bottom while that bar is up.
        webTopConstraint = wv.topAnchor.constraint(equalTo: webContainer.topAnchor)
        NSLayoutConstraint.activate([
            webTopConstraint!,
            wv.bottomAnchor.constraint(equalTo: webContainer.bottomAnchor),
            wv.leadingAnchor.constraint(equalTo: webContainer.leadingAnchor),
            wv.trailingAnchor.constraint(equalTo: webContainer.trailingAnchor),
        ])
        placeFindOverlay(above: wv)
        syncReader()
        // Its process died while in the background: reload now that it's seen.
        if tab.reloadOnSelect, tab.crashNotice == nil {
            tab.reloadOnSelect = false
            tab.recoverAfterCrash()
        }
        syncCrashPanel()
        syncUnresponsiveBar()
        if switched {
            sidebar.pageChanged() // what the agent read was another tab
            probeResponsiveness(tab) // it may have frozen while in the background
        }
        // Another tab: count its matches but don't scroll it.
        if isFindOpen { runFind(findBar.field.stringValue, reveal: false) }
        address.reset(to: Self.addressText(for: tab))
        renderTabs()
        syncChrome()
        if let request = tab.pendingHTTPPrompt {
            askHTTP(request, in: tab, httpsFailed: HTTPSOnlyPolicy.canUpgradeSilently(method: request.httpMethod))
        } else if let waiting = tab.pendingUserInfoPrompt {
            askUserInfo(waiting.url, in: tab, typed: waiting.typed)
        }
        // A download question this tab queued while in the background.
        DispatchQueue.main.async { DownloadManager.shared.askNext() }
        // A camera, microphone or location request it got meanwhile.
        askWaitingQuestionSoon()
    }

    /// Only our own start page shows an empty bar (like Safari). Any other
    /// about:blank page shows its URL, so a scripted blank page can't pose
    /// as the trusted start page.
    static func addressText(for tab: Tab) -> String? {
        if tab.showsStartPage { return nil }
        return tab.url.map(HostDisplay.displayString)
    }

    /// The tab strip's buttons, in tab order.
    var tabButtons: [NSButton] { tabStrip.arrangedSubviews.compactMap { $0 as? NSButton } }
    /// The tab strip (TabMenu.swift measures it while a tab is dragged).
    var tabStripView: NSView { tabStrip }
    /// Test aid (--reorder-test): tab moves made by drags so far.
    var tabDragMovesForTest = 0
    /// A tab being dragged off the strip (drawn dimmed until let go).
    weak var liftedTab: Tab?
    /// The insertion bar shown in this strip while another window's tab is
    /// dragged over it.
    var dropMarker: NSView?
    /// Test aid (--reorder-test): times the insertion bar was placed.
    var dropMarkerShownForTest = 0
    /// Test aid (--drop-test): links and files dropped on the tab bar that opened a tab.
    var tabBarDropsForTest = 0
    /// Test aid (--drop-test): files a drop opened in tabs of their own behind the first.
    var droppedFilesOpenedForTest = 0
    /// Runs each time the insertion bar is placed (e2e looks at it mid-drag).
    var onDropMarkerForTest: (() -> Void)?
    /// Test aid (--reorder-test): called when a dragged tab is lifted or set down.
    var onTabLiftForTest: ((Tab, Bool) -> Void)?

    func renderTabs() {
        tabStrip.arrangedSubviews.forEach { $0.removeFromSuperview() }
        normalizeTabGroups()
        let hidden = hiddenTabs()
        for (i, tab) in tabs.enumerated() {
            // A group's chip (its name and color) before its first tab.
            if let g = tab.groupID, let info = tabGroups[g], i == 0 || tabs[i - 1].groupID != g {
                addGroupChip(g, info)
            }
            // A pinned tab in the strip is compact: one letter, the full title
            // in its tooltip. A column has room for every title.
            // A collapsed column: one letter for every tab (TabColumnWidth.collapsed).
            let compact = tabAxis == .vertical && tabColumnCompact
            let label = tabAxis.label(title: tab.displayTitle, host: tab.url?.host, pinned: tab.isPinned, compact: compact)
            let b = TabButton(title: label, target: self, action: #selector(tabClicked(_:)))
            b.tab = tab
            b.controller = self
            b.tag = i
            b.bezelStyle = .recessed
            b.setButtonType(.pushOnPushOff)
            b.state = tab === current ? .on : .off
            b.font = .systemFont(ofSize: 12, weight: tab === current ? .semibold : .regular)
            b.lineBreakMode = .byTruncatingTail
            b.toolTip = tab.url.map(HostDisplay.displayString)
            if tab.isPinned {
                b.toolTip = tab.displayTitle + (b.toolTip.map { "\n" + $0 } ?? "")
                b.setAccessibilityLabel("\(tab.displayTitle), pinned")
                if tabAxis == .horizontal {
                    // Its letter always shows: past that the strip scrolls.
                    let w = b.widthAnchor.constraint(greaterThanOrEqualToConstant: CGFloat(TabStripScroll.pinnedMinimumWidth))
                    w.priority = Self.tabMinimumWidthPriority
                    w.isActive = true
                    // One letter in a compact button, never stretched across the row.
                    let most = b.widthAnchor.constraint(lessThanOrEqualToConstant: CGFloat(TabStripScroll.pinnedMaximumWidth))
                    most.priority = Self.tabMinimumWidthPriority
                    most.isActive = true
                }
            } else if tabAxis == .vertical {
                b.toolTip = tab.displayTitle + (b.toolTip.map { "\n" + $0 } ?? "")
                // VoiceOver reads the title, not the letter.
                if compact { b.setAccessibilityLabel(tab.displayTitle) }
            }
            if tab.isSuspended {
                // Dimmed title: the tab sleeps and reloads when clicked.
                b.attributedTitle = NSAttributedString(string: b.title, attributes: [
                    .foregroundColor: NSColor.tertiaryLabelColor, .font: b.font as Any])
                b.toolTip = (b.toolTip.map { $0 + "\n" } ?? "") + "Sleeping to save memory. Click to reload."
            }
            Self.markCapture(b, status: tab.captureStatus)
            Self.markAudio(b, audio: tab.audio)
            // Collapsed, a camera or audio mark takes the letter's place: in
            // ~30 pt both would clip, and the mark must always show.
            if compact, b.image != nil { b.imagePosition = .imageOnly }
            if tabAxis == .vertical, tab.isPinned, b.image == nil, !compact {
                // A column row says it's pinned with a pin (a capture or audio mark comes first).
                b.image = NSImage(systemSymbolName: "pin.fill", accessibilityDescription: nil)?
                    .withSymbolConfiguration(.init(pointSize: 9, weight: .semibold))
                b.imagePosition = .imageLeading
            }
            if tab === liftedTab { b.alphaValue = 0.45 }
            markGroup(b, tab)
            // In a collapsed group: kept in the strip (one button per tab, for
            // the drag math) but hidden; `tabFramesInWindow` puts it at its chip.
            b.isHidden = hidden[i]
            tabStrip.addArrangedSubview(b)
            if tabAxis == .horizontal {
                b.widthAnchor.constraint(lessThanOrEqualToConstant: CGFloat(TabStripScroll.maximumWidth)).isActive = true
                // Titles give way to the window: at the default (750, above
                // the window's own size, 500) 30 tabs pushed the window to
                // 5,000 pt wide, off the screen.
                b.setContentCompressionResistancePriority(Self.tabWidthPriority, for: .horizontal)
                if !tab.isPinned {
                    // Down to a readable width, never Safari's sliver: then the strip scrolls.
                    let w = b.widthAnchor.constraint(greaterThanOrEqualToConstant: CGFloat(TabStripScroll.minimumWidth))
                    w.priority = Self.tabMinimumWidthPriority
                    w.isActive = true
                }
            } else {
                // Full-width rows, title from the left, as in Chrome's and Edge's side tabs.
                b.alignment = compact ? .center : .left
                b.widthAnchor.constraint(equalTo: tabStrip.widthAnchor).isActive = true
                b.heightAnchor.constraint(equalToConstant: Self.tabRowHeightInColumn).isActive = true
            }
        }
        // Only when another tab comes to the front (a title changing in a
        // background tab, or a drag, never scrolls the list away).
        let moved = tabAxis == .horizontal && tabs.firstIndex(where: { $0 === current }) != revealedIndex
        if current !== revealedTab || moved, liftedTab == nil { revealCurrentTab() }
        // Every tab change (open, close, select, navigate, title) passes here.
        SessionManager.shared.scheduleSave()
        // Search Tabs, if up in a window listing this one, follows.
        NotificationCenter.default.post(name: .browserTabsChanged, object: self)
    }

    func syncChrome() {
        guard let tab = current else { return }
        let wv = tab.webView
        // Follows the page unless the user is typing (a focused but untouched
        // field used to freeze on the old URL).
        address.pageURLChanged(Self.addressText(for: tab))
        if addressField.stringValue != address.text { addressField.stringValue = address.text }
        backButton.isEnabled = wv.canGoBack
        forwardButton.isEnabled = wv.canGoForward
        reloadButton.image = NSImage(systemSymbolName: wv.isLoading ? "xmark" : "arrow.clockwise", accessibilityDescription: nil)
        // Window menu and Mission Control: a private window says so.
        window?.title = isPrivate ? "\(tab.displayTitle) — Private" : tab.displayTitle
        SiteInfo.configure(securityButton, for: SiteInfo.security(of: tab, httpExceptions: exceptions.https.exceptions))
        syncPopupButton()
        syncBookmarkButton()
        syncShareButton()
        syncZoomButton()
        syncCaptureButton()
        syncAudioButton()
        syncShieldLabel()
        syncReaderButton()
    }

    @objc private func tabClicked(_ sender: NSButton) {
        guard tabs.indices.contains(sender.tag) else { return }
        select(tabs[sender.tag])
    }

    // MARK: Actions

    @objc func newTab(_ sender: Any?) { addTab(url: nil) }

    @objc func closeTab(_ sender: Any?) {
        guard let tab = current else { return }
        close(tab)
    }

    /// `remember`: ⌘⇧T can bring it back. `returnTo`: the tab to show if
    /// this one was in front (a popup closing itself goes back to its opener).
    /// `avoid`: not chosen as the next tab unless it is the only one left
    /// (an opener a popup may have sent elsewhere).
    /// `batch`: Close Group marks its tabs so one ⇧⌘T reopens them together.
    func close(_ tab: Tab, remember: Bool = true, returnTo: Tab? = nil, avoid: Tab? = nil, batch: UUID? = nil, fullscreenExited: Bool = false) {
        guard let i = tabs.firstIndex(where: { $0 === tab }) else { return }
        // A full-screen page (⌘W, or its own window.close()) leaves full
        // screen first, so WebKit's window never outlives its tab.
        if tab.isFullscreen, !fullscreenExited {
            tab.exitFullscreen { [weak self, weak tab, weak returnTo, weak avoid] in
                guard let self, let tab else { return }
                self.close(tab, remember: remember, returnTo: returnTo, avoid: avoid, batch: batch, fullscreenExited: true)
            }
            return
        }
        // A tab you could hear goes: other windows' speakers recount, once it's gone.
        if tab.audio.isAudible { DispatchQueue.main.async { NotificationCenter.default.post(name: .tabAudioChanged, object: nil) } }
        // Closing the last tab closes the window: record it first so it can
        // come back like any other last-closed window.
        if tabs.count == 1, mode.savedInSession { SessionManager.shared.saveNow() }
        if remember {
            var entry = closedEntry(tab, index: i)
            entry.batch = batch
            closedTabs.push(entry)
        }
        dismissPageDialog(for: tab)
        // Its "send the form again?" question goes with it (the page can
        // close its own tab while the sheet is up); the answer is cancel.
        dismissResubmitQuestion(for: tab)
        endPagePrints(for: tab)
        tab.closeOutDialogs(otherTabPIDs: otherTabPIDs(excluding: tab))
        tab.liveWebView?.removeFromSuperview()
        tabs.remove(at: i)
        if tabs.isEmpty {
            current = nil
            closedLastTab = remember
            NotificationCenter.default.post(name: .browserTabsChanged, object: self)
            window?.close()
            return
        }
        guard tab === current else { renderTabs(); return }
        if let returnTo, tabs.contains(where: { $0 === returnTo }) { select(returnTo); return }
        // The tab that took its place, else its left neighbour, else any tab but `avoid`.
        // One that is shown first: closing a tab doesn't open a collapsed group.
        let order = ([min(i, tabs.count - 1), i - 1] + Array(tabs.indices)).filter { tabs.indices.contains($0) && tabs[$0] !== avoid }
        let pick = TabGroups.successor(candidates: order, hidden: hiddenTabs(noFront: true)) ?? min(i, tabs.count - 1)
        select(tabs[pick])
    }

    /// WebContent processes of every live tab but `tab`, in all windows.
    func otherTabPIDs(excluding tab: Tab) -> Set<Int32> {
        let all = (NSApp.delegate as? AppDelegate)?.windows.flatMap(\.tabs) ?? tabs
        return Set((all + tabs).filter { $0 !== tab }.compactMap { Tab.processID(of: $0.liveWebView) })
    }

    /// ⌘⇧T: brings back the last closed tab of this window, history included.
    /// A normal window closed after it comes back first, as in Chrome.
    @objc func reopenClosedTab(_ sender: Any?) {
        switch reopenTarget {
        case .window?: (NSApp.delegate as? AppDelegate)?.reopenClosedWindow(sender)
        case .tab?:
            // A group closed with Close Group comes back whole (the newest first, each in its place).
            let n = TabGroups.reopenCount(batches: closedTabs.entries.map(\.batch))
            var front: Tab?
            for _ in 0..<max(1, n) {
                guard let closed = closedTabs.pop() else { break }
                let tab = makeTab(selecting: false, at: closed.index, restoring: closed)
                if front == nil { front = tab }
            }
            if let front { select(front) }
        case nil: NSSound.beep()
        }
    }

    @objc func selectNextTab(_ sender: Any?) { selectTab(offset: 1) }
    @objc func selectPreviousTab(_ sender: Any?) { selectTab(offset: -1) }

    func selectTab(offset: Int) {
        guard let cur = current, let i = tabs.firstIndex(where: { $0 === cur }),
              let j = TabGroups.cycle(from: i, offset: offset, hidden: hiddenTabs()) else { return }
        // A collapsed group's tabs are skipped, as in Chrome and Firefox.
        if tabs[j] !== cur { select(tabs[j]) }
    }

    /// ⌘1…⌘8 select that tab, ⌘9 the last one.
    func selectTab(digit: Int) {
        guard let j = TabNavigation.index(forDigit: digit, count: tabs.count) else { return }
        if tabs[j] !== current { select(tabs[j]) }
    }

    /// Site info popover (connection, certificate, HTTPS-only exception).
    @objc func showSiteInfo(_ sender: Any?) {
        guard let tab = current, !securityButton.isHidden else { return }
        siteInfoPopover?.close()
        let top = MediaSite.key(tab.committedURL)
        let popover = SiteInfo.popover(for: tab, httpExceptions: exceptions.https.exceptions,
                                       mediaAllowed: top.isEmpty ? [] : exceptions.media.allowedDevices(onTop: top),
                                       mediaThisPage: top.isEmpty ? [] : tab.pageMedia.allowedDevices(onTop: top),
                                       onStopMedia: { [weak self] in self?.stopAllowingMedia(onTop: top) },
                                       locationAllowed: exceptions.location.isAllowed(onTop: top),
                                       locationThisPage: tab.pageLocation.isAllowed(onTop: top),
                                       onStopLocation: { [weak self] in self?.stopAllowingLocation(onTop: top) },
                                       siteDataStore: dataStore,
                                       onClearSiteData: { [weak self] name in self?.confirmClearSiteData(siteName: name) },
                                       blocking: blockingInfo(for: tab),
                                       onToggleBlocking: { [weak self, weak tab] in
                                           guard let tab else { return }
                                           self?.toggleBlocking(in: tab)
                                       },
                                       autoplay: autoplayChoice(for: tab),
                                       onAutoplay: { [weak self, page = tab.committedURL] policy in
                                           self?.setAutoplay(policy, forPage: page)
                                       }) { [weak self, weak tab] host in
            self?.siteInfoPopover?.close()
            self?.exceptions.https.revokeHTTP(for: host)
            NotificationCenter.default.post(name: SiteInfo.exceptionsChanged, object: nil)
            // A fresh navigation goes through HTTPS-only again (https first, then ask).
            if let tab, let url = tab.url, url.host?.lowercased() == host.lowercased() { tab.load(url) }
            self?.syncChrome()
        }
        siteInfoPopover = popover
        popover.show(relativeTo: securityButton.bounds, of: securityButton, preferredEdge: .minY)
    }

    /// Closes Site Info and lets it go (an inactive app may hold the
    /// closing animation, and `isShown` with it).
    func siteInfoPopoverClose() {
        siteInfoPopover?.close()
        siteInfoPopover = nil
    }

    // MARK: Bookmarks

    /// The browser window the menus act on.
    static var front: BrowserWindowController? {
        NSApp.keyWindow?.windowController as? BrowserWindowController
            ?? NSApp.mainWindow?.windowController as? BrowserWindowController
            ?? (NSApp.delegate as? AppDelegate)?.windows.last { $0.window?.isVisible == true }
    }

    /// The page in this tab as a bookmark can hold it (nil: start page, not
    /// http(s), or a crashed/blank tab).
    /// While a load is in flight `webView.url` is already the address being
    /// loaded; the page on screen is the committed one, so that is what ⌘D
    /// saves (a stalled navigation to another site can't be bookmarked by
    /// accident). Idle, `webView.url` also follows same-page pushState.
    var bookmarkableURL: URL? {
        guard let tab = current, !tab.showsStartPage else { return nil }
        let url: URL?
        if let wv = tab.liveWebView {
            url = wv.isLoading ? tab.committedURL : wv.url
        } else {
            url = tab.url
        }
        return Bookmarks.canBookmark(url) ? url : nil
    }

    var currentBookmark: Bookmark? { BookmarkManager.shared.bookmark(for: bookmarkableURL) }

    func syncBookmarkButton() {
        let url = bookmarkableURL
        bookmarkButton.isHidden = url == nil
        let saved = url.flatMap { BookmarkManager.shared.bookmark(for: $0) } != nil
        bookmarkButton.image = NSImage(systemSymbolName: saved ? "star.fill" : "star",
                                       accessibilityDescription: saved ? "Edit Bookmark" : "Bookmark This Page")
        bookmarkButton.contentTintColor = saved ? .controlAccentColor : nil
        bookmarkButton.toolTip = saved ? "Edit Bookmark (⌘D)" : "Bookmark This Page (⌘D)"
    }

    /// ⌘D, the star, or the menu: saves the page at once and opens the
    /// popover to rename or remove it (on a saved page: just the popover).
    @objc func bookmarkPage(_ sender: Any?) {
        guard let url = bookmarkableURL, let tab = current else { NSSound.beep(); return }
        if let open = bookmarkPopover, open.popover.isShown { open.done(nil); return }
        let existing = BookmarkManager.shared.bookmark(for: url)
        guard let b = existing ?? BookmarkManager.shared.add(url, title: tab.title) else { NSSound.beep(); return }
        syncBookmarkButton()
        let pop = BookmarkPopover(bookmark: b, isNew: existing == nil)
        bookmarkPopover = pop
        pop.show(relativeTo: bookmarkButton)
    }

    /// ⌘-click on a bookmark: a new tab after this one, left in the background.
    // MARK: Zoom

    @objc func zoomIn(_ sender: Any?) { zoom(.zoomIn) }
    @objc func zoomOut(_ sender: Any?) { zoom(.zoomOut) }
    @objc func actualSize(_ sender: Any?) { zoom(.actualSize) }

    func zoom(_ key: ZoomKey) {
        guard let tab = current else { return }
        if zoomReader(key) { return }
        ZoomManager.shared.zoom(key, in: tab)
        zoomChanged()
    }

    private func zoomChanged() {
        syncZoomButton()
        // Highlights are in view coordinates: recount at the new size.
        if isFindOpen { runFind(findBar.field.stringValue, reveal: false) }
    }

    func syncZoomButton() {
        let f = current?.liveWebView?.pageZoom ?? 1
        let hide = current == nil || SiteZoom.isDefault(f)
        zoomButton.isHidden = hide
        guard !hide else { return }
        let pct = SiteZoom.percent(f)
        zoomButton.title = pct
        zoomButton.toolTip = "Zoom \(pct). Click for Actual Size (⌘0)"
        zoomButton.setAccessibilityLabel("Zoom \(pct), reset to actual size")
    }

    func openInBackgroundTab(_ url: URL) {
        let at = (tabs.firstIndex { $0 === current } ?? tabs.count - 1) + 1
        // `user@` addresses ask first, and only the front tab can ask.
        if URLUserInfo.has(url) {
            makeTab(selecting: true, at: at)
            open(url, typed: true)
            return
        }
        makeTab(selecting: false, at: at).load(url)
    }

    /// Several pages behind the current tab, in the order given (Show All
    /// History's ⌘-Return). A `user@` address is still asked about first, in
    /// front, as `openInBackgroundTab` does; only one can ask at a time, so
    /// another one in the same batch (or one while a sheet is up) is left
    /// out rather than loaded unasked. Returns whether a question is up.
    @discardableResult
    func openInBackgroundTabs(_ urls: [URL]) -> Bool {
        var previous: Int?
        var asked = false
        for url in urls {
            let at = HistoryOpen.backgroundIndex(previous: previous, current: tabs.firstIndex { $0 === current }, count: tabs.count)
            let tab: Tab
            if URLUserInfo.has(url) {
                guard !asked, window?.attachedSheet == nil else { continue }
                tab = makeTab(selecting: true, at: at)
                open(url, typed: true)
                asked = true
            } else {
                tab = makeTab(selecting: false, at: at)
                tab.load(url)
            }
            previous = tabs.firstIndex { $0 === tab }
        }
        return asked
    }

    @objc func focusAddressBar(_ sender: Any?) { window?.makeFirstResponder(addressField) }
    @objc func goBack(_ sender: Any?) {
        guard let tab = current else { return }
        tab.flushSuppressedDialogs()
        tab.userResend = Tab.historyMark(to: tab.webView.backForwardList.backItem)
        tab.webView.goBack()
    }
    @objc func goForward(_ sender: Any?) {
        guard let tab = current else { return }
        tab.flushSuppressedDialogs()
        tab.userResend = Tab.historyMark(to: tab.webView.backForwardList.forwardItem)
        tab.webView.goForward()
    }
    @objc func reload(_ sender: Any?) {
        // ⌘R on a crashed page goes through the panel's Reload (a form
        // result is never re-posted).
        if current?.crashNotice != nil { reloadCrashedPage(sender); return }
        // A hung page never finishes a reload (WebKit waits on its process).
        // The toolbar button showing X (page frozen while loading) means
        // stop: it stops the page and does not load it again.
        if let tab = current, tab.unresponsive.isUnresponsive {
            if (sender as AnyObject?) === reloadButton, tab.liveWebView?.isLoading == true {
                stopUnresponsivePage(sender, askIfShared: true)
            } else {
                reloadUnresponsivePage(tab)
            }
            return
        }
        guard let tab = current else { return }
        let wv = tab.webView
        tab.flushSuppressedDialogs()
        if wv.isLoading {
            wv.stopLoading()
        } else {
            // A form result asks before its form goes again (decidePolicyFor).
            tab.userResend = Tab.reloadMark()
            wv.reload()
        }
    }

    /// ⌥⌘R (View ▸ Reload Page From Origin): ⌘R without the cache. Never a
    /// stop toggle; a form result asks like ⌘R; a crashed or frozen page
    /// takes ⌘R's own path.
    @objc func reloadFromOrigin(_ sender: Any?) {
        guard let tab = current else { return }
        if tab.crashNotice != nil || tab.unresponsive.isUnresponsive { reload(sender); return }
        tab.flushSuppressedDialogs()
        tab.userResend = Tab.reloadMark()
        tab.webView.reloadFromOrigin()
    }

    /// ⌘. (View ▸ Stop): stops the page loading. A frozen page gets the
    /// toolbar X's Stop Page (WebKit can't stop a load its process holds).
    /// Stop applies: a page is loading and no sheet is up (a sheet's own
    /// answer must not be cut short by stopping its page).
    var canStopLoading: Bool { current?.liveWebView?.isLoading == true && window?.attachedSheet == nil }

    @objc func stopLoading(_ sender: Any?) {
        guard let tab = current, canStopLoading else { return }
        if tab.unresponsive.isUnresponsive { stopUnresponsivePage(sender, askIfShared: true); return }
        tab.webView.stopLoading()
    }

    /// ⌥⌘L / toolbar: the downloads list (toggles).
    @objc func showDownloads(_ sender: Any?) {
        if let p = downloadsPopover, p.isShown { p.close(); return }
        downloadsButton.isHidden = false
        window?.contentView?.layoutSubtreeIfNeeded()
        let p = NSPopover()
        p.behavior = .transient
        p.contentViewController = DownloadsViewController(store: exceptions)
        downloadsPopover = p
        p.show(relativeTo: downloadsButton.bounds, of: downloadsButton, preferredEdge: .minY)
    }

    @objc func toggleAgent(_ sender: Any?) {
        sidebar.view.isHidden.toggle()
        if !sidebar.view.isHidden {
            window?.contentView?.layoutSubtreeIfNeeded()
            split.setPosition(max(320, split.bounds.width - 380), ofDividerAt: 0)
            sidebar.focus()
        }
    }

    func showAgent() { if sidebar.view.isHidden { toggleAgent(nil) } }

    // MARK: Find in page

    /// Find searches the Reader article while Reader is over the current
    /// tab's page, and the page otherwise.
    var findsInReader: Bool {
        FindTarget.of(readerOpen: current?.readerHTML != nil, readerOnScreen: readerViewStorage?.superview != nil) == .reader
    }

    /// Runs `call` in the find world of what find searches now.
    func findCall(_ call: String, _ args: [String: Any] = [:], completion: @escaping (Any?) -> Void = { _ in }) {
        if findsInReader, let rv = readerViewStorage { rv.findCall(call, args, completion: completion) }
        else if let tab = current { tab.findCall(call, args, completion: completion) }
        else { completion(nil) }
    }

    /// Highlights reported by find.js in `view` (the page or the Reader
    /// article). Reports from an older search (a page back from the
    /// back/forward cache, a superseded query) are dropped.
    func showFindRects(_ current: [FindGeometry.Rect], _ others: [FindGeometry.Rect], viewportWidth: Double,
                       generation: Int, in view: NSView) {
        guard isFindOpen, generation == findGeneration else { return }
        let size = view.bounds.size
        func map(_ r: [FindGeometry.Rect]) -> [NSRect] {
            FindGeometry.toView(r, viewportWidth: viewportWidth, viewWidth: size.width, viewHeight: size.height)
                .map { NSRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height) }
        }
        findOverlay.current = map(current)
        findOverlay.others = map(others)
    }

    /// Reader went up or down over the current page: the highlights go over
    /// the Reader view, and an open find bar searches the new target again
    /// (count only, no scroll), after stopping the old one.
    func findTargetMayHaveChanged(wasReader: Bool) {
        let reader = findsInReader
        if reader, let rv = readerViewStorage { placeFindOverlay(above: rv) }
        findBar.field.placeholderString = reader ? "Find in Reader" : "Find on Page"
        guard isFindOpen, reader != wasReader else { return }
        if wasReader { readerViewStorage?.findCall("return zsFind.stop();") { _ in } }
        else { current?.findCall("return zsFind.stop();") { _ in } }
        findOverlay.current = []; findOverlay.others = []
        // A page still loading (a commit closed Reader) is searched by its didFinish.
        if !reader, current?.liveWebView?.isLoading == true {
            findGeneration += 1
            find.clear(); findBar.show(find)
            return
        }
        runFind(findBar.field.stringValue, reveal: false)
    }

    /// Whether the search that waits for the Reader article scrolls to its first match.
    private var readerFindReveal = false

    /// The Reader article finished loading (or failed to): search it if find is open.
    func readerFindLoaded() {
        guard isFindOpen, findsInReader else { return }
        let reveal = readerFindReveal
        readerFindReveal = false
        runFind(findBar.field.stringValue, reveal: reveal)
    }

    func placeFindOverlay(above wv: NSView) {
        findOverlay.current = []; findOverlay.others = []
        findOverlay.translatesAutoresizingMaskIntoConstraints = false
        webContainer.addSubview(findOverlay, positioned: .above, relativeTo: wv)
        NSLayoutConstraint.activate([
            findOverlay.topAnchor.constraint(equalTo: wv.topAnchor),
            findOverlay.bottomAnchor.constraint(equalTo: wv.bottomAnchor),
            findOverlay.leadingAnchor.constraint(equalTo: wv.leadingAnchor),
            findOverlay.trailingAnchor.constraint(equalTo: wv.trailingAnchor),
        ])
    }

    /// ⌘F: opens the find bar (or focuses it) with its text selected.
    @objc func showFind(_ sender: Any?) {
        // With Reader up, find searches the article (findsInReader).
        if !isFindOpen {
            findBar.isHidden = false
            findBarHeight?.constant = 34
            window?.contentView?.layoutSubtreeIfNeeded()
            if !findBar.field.stringValue.isEmpty { runFind(findBar.field.stringValue) }
        }
        window?.makeFirstResponder(findBar.field)
        findBar.field.currentEditor()?.selectAll(nil)
    }

    /// ⌘G / ⇧⌘G: next or previous match; opens the bar if it was closed.
    @objc func findNext(_ sender: Any?) { findStepOrOpen(forward: true) }
    @objc func findPrevious(_ sender: Any?) { findStepOrOpen(forward: false) }

    private func findStepOrOpen(forward: Bool) {
        if !isFindOpen {
            showFind(nil)
            return // reopening searches again and shows the first match
        }
        findStep(forward: forward)
    }

    /// Typing waits 120 ms for the next key, so a fast typist runs one search,
    /// not one per letter (less jank, and a page timing its own main thread
    /// can't count keystrokes from the search work).
    func findTextChanged(_ text: String) {
        findDebounce?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.runFind(text) }
        findDebounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }
    private var findDebounce: DispatchWorkItem?
    /// Generation of a search that hasn't answered yet. Any newer search,
    /// close or navigation bumps the generation, which clears it.
    private var inFlightGeneration: Int?
    private var findInFlight: Bool { inFlightGeneration == findGeneration }

    func findStep(forward: Bool) {
        // Return right after typing: search the new text first.
        if let pending = findDebounce, !pending.isCancelled { pending.cancel(); runFind(findBar.field.stringValue); return }
        // A search is still running: its result will show the first match;
        // stepping through the old count would flicker and be lost.
        if findInFlight { return }
        guard current != nil, let i = find.step(forward: forward) else { NSSound.beep(); return }
        findBar.show(find)
        findCall("return zsFind.show(i);", ["i": i])
    }

    /// Searches the current page for `text` in the isolated find world.
    /// `reveal`: scroll the first match into view (typing); a page that just
    /// loaded or a tab switched to only gets its count and highlights.
    func runFind(_ text: String, reveal: Bool = true) {
        findDebounce?.cancel(); findDebounce = nil
        findGeneration += 1
        let generation = findGeneration
        guard let tab = current, let q = FindSession.normalized(text) else {
            find.clear()
            findBar.show(find)
            findOverlay.current = []; findOverlay.others = []
            findCall("return zsFind.stop();")
            return
        }
        inFlightGeneration = generation
        // The Reader article is still loading: its load searches again. The
        // count shown until then isn't the old target's.
        if findsInReader, readerViewStorage?.isWaitingForLoad == true {
            readerFindReveal = reveal
            find.clear(); findBar.show(find)
            return
        }
        let inReader = findsInReader
        findCall("return zsFind.search(q, g);", ["q": q, "g": generation]) { [weak self, weak tab] value in
            guard let self, generation == self.findGeneration else { return }
            self.inFlightGeneration = nil
            guard let tab, tab === self.current, self.isFindOpen, self.findsInReader == inReader else { return }
            let result = value as? [String: Any]
            let count = (result?["count"] as? NSNumber)?.intValue ?? 0
            let capped = (result?["capped"] as? NSNumber)?.boolValue ?? false
            self.find.setResults(query: q, count: count, capped: capped)
            self.findBar.show(self.find)
            self.findCall(reveal ? "return zsFind.show(0);" : "zsFind.report(); return true;")
            self.onFindResult?(self.find)
        }
    }

    /// Test aid: called after every search with the new state.
    var onFindResult: ((FindSession) -> Void)?

    /// Done / Escape: hides the bar and the highlights. Unlike Safari, the
    /// match is not turned into a page selection, so the page can't read it.
    @objc func closeFind() {
        guard isFindOpen else { return }
        findDebounce?.cancel(); findDebounce = nil
        findGeneration += 1
        findCall("return zsFind.stop();")
        findOverlay.current = []; findOverlay.others = []
        let hadFocus = window?.firstResponder === findBar.field.currentEditor()
        findBar.isHidden = true
        findBarHeight?.constant = 0
        find.clear()
        findBar.show(find)
        if hadFocus || window?.firstResponder == nil {
            window?.makeFirstResponder(findsInReader ? readerViewStorage?.webView : current?.liveWebView)
        }
    }

    // MARK: NSTextFieldDelegate

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard control === addressField else { return false }
        switch selector {
        case #selector(NSResponder.cancelOperation(_:)):
            // Escape: drop what was typed and show the page's address again.
            suggestions.close()
            if let tab = current { address.reset(to: Self.addressText(for: tab)) }
            addressField.stringValue = address.text
            typedPrefix = ""
            window?.makeFirstResponder(current?.liveWebView)
            return true
        case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveUp(_:)):
            guard suggestions.isShown else { return false }
            suggestions.move(selector == #selector(NSResponder.moveDown(_:)) ? 1 : -1)
            // Never show one address while Return would open another: with a
            // row highlighted the field shows only what was typed.
            if suggestions.selectedRow != nil, addressField.stringValue != typedPrefix,
               let editor = addressField.currentEditor() as? NSTextView {
                completing = true
                let all = NSRange(location: 0, length: (editor.string as NSString).length)
                if editor.shouldChangeText(in: all, replacementString: typedPrefix) {
                    editor.replaceCharacters(in: all, with: typedPrefix)
                    editor.didChangeText()
                }
                completing = false
                address.userTyped(typedPrefix)
            }
            return true
        case #selector(NSResponder.deleteBackward(_:)), #selector(NSResponder.deleteForward(_:)):
            // ⇧⌫ on a highlighted page forgets it (Chrome's gesture).
            guard NSApp.currentEvent?.modifierFlags.contains(.shift) == true else { return false }
            return forgetHighlightedSuggestion()
        case #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)), #selector(NSResponder.insertLineBreak(_:)):
            // ⌥Return / ⌃Return; the same commands from other keys (⌃O) stay text edits.
            guard addressEditor.returnFlags != nil else { return false }
            return self.control(control, textView: textView, doCommandBy: #selector(NSResponder.insertNewline(_:)))
        case #selector(NSResponder.insertNewline(_:)):
            // ⌘, ⇧⌘, ⌥ or ⇧ held: a new tab or window (AddressReturn).
            let flags = addressEditor.returnFlags ?? NSApp.currentEvent?.modifierFlags
            // ⌃Return on a bare name: www.<name>.com. Only a real Return key
            // press, never while an input method composes, and a highlighted
            // suggestion row still wins; anything else stays a plain Return.
            if let f = addressEditor.returnFlags, AddressReturn.completesDotCom(Self.returnKeys(f)),
               !textView.hasMarkedText(), suggestions.selectedRow == nil,
               let url = Omnibox.dotCom(barTextWithoutCompletion(textView)) {
                go(url, .currentTab)
                return true
            }
            let target = returnTarget(flags)
            if let row = suggestions.selectedRow { pick(row, target); return true }
            if let url = Omnibox.url(for: addressField.stringValue) { go(url, target) }
            return true
        case NSSelectorFromString("noop:") where addressEditor.returnFlags != nil && !textView.hasMarkedText():
            // Not while an input method composes: the text isn't typed yet.
            // ⌘Return has no text binding: AppKit sends noop:, still a Return.
            return self.control(control, textView: textView, doCommandBy: #selector(NSResponder.insertNewline(_:)))
        default:
            return false
        }
    }

    // MARK: Paste and Go

    private lazy var addressEditor: AddressFieldEditor = {
        let e = AddressFieldEditor()
        e.isFieldEditor = true
        e.isRichText = false
        e.allowsUndo = true
        // An address is never "corrected": no smart quotes or dashes
        // (`--` → `—`), text replacements, spelling fixes or link detection.
        e.isAutomaticQuoteSubstitutionEnabled = false
        e.isAutomaticDashSubstitutionEnabled = false
        e.isAutomaticTextReplacementEnabled = false
        e.isAutomaticSpellingCorrectionEnabled = false
        e.isAutomaticLinkDetectionEnabled = false
        e.isAutomaticDataDetectionEnabled = false
        e.controller = self
        return e
    }()

    /// The address bar edits with its own field editor (its menu has
    /// Paste and Go); every other field keeps the window's shared one.
    func windowWillReturnFieldEditor(_ sender: NSWindow, to client: Any?) -> Any? {
        (client as AnyObject?) === addressField ? addressEditor : nil
    }

    /// Adds Paste and Go / Paste and Search after the menu's Paste (or at
    /// the top when there is none), unless a sheet is up.
    func addPasteAndGo(to menu: NSMenu) {
        guard window?.attachedSheet == nil, current != nil,
              !menu.items.contains(where: { $0.identifier == PasteAndGoMenu.identifier }),
              let item = PasteAndGoMenu.menuItem(target: self) else { return }
        let paste = menu.items.firstIndex { $0.action == #selector(NSText.paste(_:)) }
        menu.insertItem(item, at: paste.map { $0 + 1 } ?? 0)
        if paste == nil, menu.items.count > 1 { menu.insertItem(.separator(), at: 1) }
    }

    /// Paste and Go: the same path as typing the text and pressing Return
    /// (user-info sheet, tracking IDs removed, HTTPS-only).
    @objc func pasteAndGo(_ sender: Any?) {
        guard window?.attachedSheet == nil, current != nil,
              let item = PasteAndGoMenu.chosen(sender) else { NSSound.beep(); return }
        addressField.stringValue = item.text
        open(item.url, typed: true)
    }

    /// Loads `url` in the current tab from the address bar or History menu,
    /// or in `target`, a tab behind it (⌘Return), the same way.
    func open(_ url: URL, typed: Bool, userInfoApproved: Bool = false, in target: Tab? = nil) {
        suggestions.close()
        typedPrefix = ""
        guard let tab = target ?? current else { return }
        let front = tab === current
        // `paypal.com@evil.com` typed, pasted or picked: asked here, before
        // anything loads (WebKit may move a browser load's user info out of
        // the URL before the policy decision sees it).
        if !userInfoApproved, URLUserInfo.needsConfirmation(to: url, from: tab.committedURL) {
            // Only the front tab can ask: a tab behind never loads it unasked.
            guard front else { return }
            askUserInfo(url, in: tab, typed: true)
            address.reset(to: Self.addressText(for: tab))
            syncChrome()
            return
        }
        if userInfoApproved { tab.approvedUserInfoURL = url }
        // WebKit holds the load while a dialog waits for its answer.
        tab.flushSuppressedDialogs()
        tab.dialogThrottle.reset()
        // ?fbclid=, ?gclid=, …: the browser asks for the clean address itself.
        var url = url
        if let cleaned = LinkTracking.clean(url), !exceptions.blocking.isOff(forPage: url) {
            if tab.approvedUserInfoURL == url { tab.approvedUserInfoURL = cleaned.url }
            url = cleaned.url
            tab.pendingStripped = cleaned
        }
        let navigation = tab.webView.load(URLRequest(url: url))
        tab.typedLoad = typed ? navigation : nil
        // The user took this tab over: the page that opened it may no
        // longer close it with window.close().
        tab.openedByPage = false
        // The next main-frame policy decision is this load's own.
        tab.typedAwaitingPolicy = typed
        guard front else { return syncChrome() }
        window?.makeFirstResponder(tab.webView)
        // Show what the web view actually has, not what was typed.
        address.reset(to: Self.addressText(for: tab))
        syncChrome()
    }

    /// Return in the address bar, from the keys held (AddressReturn):
    /// this tab, a new tab behind or in front, or a new window (private
    /// from a private window). The same checks as Return for each.
    func go(_ url: URL, _ target: AddressReturn.Target) {
        let target = AddressReturn.mustBeInFront(target, hasUserInfo: URLUserInfo.has(url))
        guard case .currentTab = target else {
            // This tab's bar shows its own page again, as after Escape.
            suggestions.close()
            typedPrefix = ""
            if let tab = current { address.reset(to: Self.addressText(for: tab)) }
            addressField.stringValue = address.text
            window?.makeFirstResponder(current?.liveWebView)
            if case .newTab(let foreground) = target {
                let at = (tabs.firstIndex { $0 === current } ?? tabs.count - 1) + 1
                // Joins this tab's group, as a ⌘-clicked link's tab does.
                let opener = current
                let tab = makeTab(selecting: foreground, at: at, openedFrom: opener)
                open(url, typed: true, in: tab)
            } else {
                let w = BrowserWindowController(initialURL: nil, mode: mode)
                (NSApp.delegate as? AppDelegate)?.show(w)
                w.open(url, typed: true)
            }
            return
        }
        open(url, typed: true)
    }

    /// What the bar shows, minus an inline completion still selected after
    /// what was typed. An accepted completion (→, End) is the text itself.
    func barTextWithoutCompletion(_ editor: NSTextView) -> String {
        let text = editor.string as NSString
        let typed = (typedPrefix as NSString).length
        let sel = editor.selectedRange()
        let live = typed > 0 && sel.length > 0 && sel.location == typed && NSMaxRange(sel) == text.length
            && (editor.string).hasPrefix(typedPrefix)
        return live ? typedPrefix : editor.string
    }

    static func returnKeys(_ f: NSEvent.ModifierFlags) -> AddressReturn.Keys {
        AddressReturn.Keys(command: f.contains(.command), shift: f.contains(.shift), option: f.contains(.option), control: f.contains(.control))
    }

    /// Where the Return being handled opens, from its modifier keys.
    func returnTarget(_ flags: NSEvent.ModifierFlags? = NSApp.currentEvent?.modifierFlags) -> AddressReturn.Target {
        let f = flags ?? []
        return AddressReturn.target(command: f.contains(.command), shift: f.contains(.shift), option: f.contains(.option),
                                    control: f.contains(.control), switchToNewTabs: Self.switchesToNewTabs)
    }

    private func pick(_ row: SuggestionsPopup.Row, _ target: AddressReturn.Target = .currentTab) {
        switch row {
        case .bookmark(let b): if let url = URL(string: b.url) { go(url, target) }
        case .page(let e): if let url = URL(string: e.url) { go(url, target) }
        case .search(let q): if let url = Omnibox.url(for: q) { go(url, target) }
        case .tab(let t): switchToTab(t)
        }
    }

    /// Open tabs as the address bar matches them, taken on the first
    /// keystroke of an edit (titles folded once) and dropped when it ends.
    private var switchTabItems: [TabSearch.Item<ObjectIdentifier>]?
    private var switchTabs: [ObjectIdentifier: WeakTabRef] = [:]

    /// "Switch to Tab" rows for what was typed: the same windows Search
    /// Tabs lists (a private window: its own tabs only), never this tab.
    private func switchTabRows(for typed: String) -> [SuggestionsPopup.SwitchTab] {
        guard typed.trimmingCharacters(in: .whitespacesAndNewlines).count >= TabSearch.switchMinLength else { return [] }
        if switchTabItems == nil {
            let all = (NSApp.delegate as? AppDelegate)?.windows ?? [self]
            var items: [TabSearch.Item<ObjectIdentifier>] = []
            switchTabs = [:]
            for w in TabSearch.scope(from: self, isPrivate: \.isPrivate, all: all, same: { $0 === $1 }) {
                for t in w.tabs where !t.closing {
                    let id = ObjectIdentifier(t)
                    switchTabs[id] = WeakTabRef(tab: t)
                    items.append(.init(id: id, title: t.displayTitle, url: t.url, lastActive: t.lastActive))
                }
            }
            switchTabItems = items
        }
        let cur = current.map(ObjectIdentifier.init)
        // Closed since the edit began: out before ranking, so they don't take a row.
        let live = (switchTabItems ?? []).filter { switchTabs[$0.id]?.tab.map { !$0.closing } ?? false }
        return TabSearch.switchCandidates(live, typed: typed, excluding: cur).compactMap { item in
            guard let t = switchTabs[item.id]?.tab, !t.closing else { return nil }
            return SuggestionsPopup.SwitchTab(id: item.id, title: t.displayTitle, host: TabSearch.shownHost(t.url), url: t.url)
        }
    }

    /// Picked "Switch to Tab": this window's bar shows its page's address
    /// again, then the tab comes to the front wherever it is now.
    private func switchToTab(_ row: SuggestionsPopup.SwitchTab) {
        suggestions.close()
        typedPrefix = ""
        if let tab = current { address.reset(to: Self.addressText(for: tab)) }
        addressField.stringValue = address.text
        let cached = switchTabs[row.id]?.tab
        switchTabItems = nil
        switchTabs = [:]
        let all = [self] + ((NSApp.delegate as? AppDelegate)?.windows ?? [])
        guard let tab = cached, !tab.closing,
              let w = all.first(where: { w in w.isPrivate == isPrivate && (isPrivate ? w === self : true) && w.tabs.contains { $0 === tab } })
        else { NSSound.beep(); return }
        // This window's bar stops editing (as after Escape or a load), so
        // coming back to it finds the page focused.
        if w !== self { window?.makeFirstResponder(current?.liveWebView) }
        if let win = w.window {
            if win.isMiniaturized { win.deminiaturize(nil) }
            if w !== self { win.makeKeyAndOrderFront(nil) }
        }
        if w.current !== tab { w.select(tab) }
        w.window?.makeFirstResponder(tab.liveWebView)
    }

    /// ⇧⌫: forgets the highlighted history page. Bookmarks and the search
    /// row are never removed this way (false: the key edits the text).
    func forgetHighlightedSuggestion() -> Bool {
        guard case .page(let e)? = suggestions.selectedRow else { return false }
        forgetSuggestion(e)
        return true
    }

    func forgetSuggestion(_ e: HistoryEntry) {
        HistoryManager.shared.remove(url: e.url)
        refreshSuggestions()
    }

    private var completing = false

    func controlTextDidChange(_ obj: Notification) {
        guard (obj.object as? NSTextField) === addressField, !completing else { return }
        let text = addressField.stringValue
        // Complete inline only when the user added text at the end (never
        // after a delete, so Delete removes the completion like Safari).
        let grew = text.count > typedPrefix.count && text.hasPrefix(typedPrefix)
        typedPrefix = text
        // Not while an input method is composing (would break Japanese/Chinese input).
        if grew, let editor = addressField.currentEditor() as? NSTextView, !editor.hasMarkedText(),
           editor.selectedRange().location == (text as NSString).length,
           HistoryManager.shared.enabled,
           let rest = HistoryManager.shared.history.inlineCompletion(for: text, now: Date()) {
            // Through the text system, so ⌘Z undoes it cleanly.
            let end = NSRange(location: (text as NSString).length, length: 0)
            completing = true
            if editor.shouldChangeText(in: end, replacementString: rest) {
                editor.replaceCharacters(in: end, with: rest)
                editor.didChangeText()
                editor.setSelectedRange(NSRange(location: end.location, length: (rest as NSString).length))
            }
            completing = false
        }
        address.userTyped(addressField.stringValue)
        refreshSuggestions()
    }

    private func refreshSuggestions() {
        let mgr = HistoryManager.shared, marks = BookmarkManager.shared.bookmarks
        // Bookmarks and open tabs are suggested even with history off.
        guard addressField.currentEditor() != nil else { suggestions.close(); return }
        let tabs = switchTabRows(for: typedPrefix)
        guard mgr.enabled || !marks.isEmpty || !tabs.isEmpty else { suggestions.close(); return }
        suggestions.show(SuggestionsPopup.rows(for: typedPrefix, history: mgr.enabled ? mgr.history : nil, bookmarks: marks, now: Date(), tabs: tabs),
                         below: addressField)
    }

    /// Focus left the bar without Return (e.g. a click into the page): drop
    /// the typed text so later navigations always show the real URL.
    func controlTextDidEndEditing(_ obj: Notification) {
        guard (obj.object as? NSTextField) === addressField else { return }
        suggestions.close()
        typedPrefix = ""
        switchTabItems = nil
        switchTabs = [:]
        guard let tab = current else { return }
        address.reset(to: Self.addressText(for: tab))
        addressField.stringValue = address.text
    }

    func windowDidResignKey(_ notification: Notification) { suggestions.close(); tabSearch?.close(); hideLinkStatus() }
    func windowDidResize(_ notification: Notification) {
        suggestions.close()
        hideLinkStatus() // placed for the old size
        // Once per resize, not per frame of a live one (windowDidEndLiveResize).
        if window?.inLiveResize != true { keepCurrentTabInViewAfterResize() }
    }

    func windowDidEndLiveResize(_ notification: Notification) { keepCurrentTabInViewAfterResize() }

    // MARK: WKNavigationDelegate / WKUIDelegate

    var onFinishLoad: ((Tab) -> Void)?

    /// A clicked link to another site in a pinned tab: re-asked as the page's
    /// own `window.open(url, '_blank', 'noopener')`, run in our isolated world
    /// with the page's origin. So the new tab is an ordinary link-opened tab:
    /// the request is the page's (Referer and SameSite cookies as for any
    /// cross-site link, never a fresh browser-started load), and it goes
    /// through the pop-up path: budget, opener host for download consent, the
    /// tab's mute. Not for server redirects (sign-in flows stay in the tab)
    /// or clicks with a modifier key or another button.
    /// The pop-up gate decides first: over its budget (a pop-up allowed in
    /// the last second, a burst) the link loads in the tab as usual. It
    /// spends the window's click budget, so a pop-up from a click within the
    /// next second is blocked like a second pop-up would be. The page's own
    /// activation is the user's click either way.
    private func opensPinnedLinkElsewhere(_ action: WKNavigationAction, in tab: Tab, webView: WKWebView) -> Bool {
        guard tab.isPinned, action.navigationType == .linkActivated,
              action.modifierFlags.isDisjoint(with: [.command, .shift, .option, .control]), action.buttonNumber <= 1,
              WKNavigationAction.instancesRespond(to: NSSelectorFromString("_isRedirect")),
              (action.value(forKey: "_isRedirect") as? Bool) == false else { return false }
        let userClick = PopupBlocker.hasGestureFlag && PopupBlocker.isUserInitiated(action)
        // KVC: WebKit can hand us a nil sourceFrame despite the non-optional type.
        let source = action.value(forKey: "sourceFrame") as? WKFrameInfo
        guard TabPinning.linkOpensNewTab(isPinned: true, userClick: userClick, method: action.request.httpMethod,
                                         fromMainFrame: source?.isMainFrame == true, current: tab.committedURL,
                                         target: action.request.url),
              let url = action.request.url,
              case .allow = tab.popupGate.decide(userInitiated: true, siteAllowed: false,
                                                 now: ProcessInfo.processInfo.systemUptime, burst: &popupBurst) else { return false }
        reaskAsNewTab(url, foreground: true, noReferrer: action.request.value(forHTTPHeaderField: "Referer") == nil, in: tab, webView: webView)
        return true
    }

    /// ⌘-click (⌘⇧ to switch to it) or a middle click on a link that would
    /// load in this tab: it opens in a new tab instead, re-asked the same way
    /// as a pinned tab's link (the page's own noopener window.open, so the
    /// request is the link's: Referer and SameSite cookies as for the click,
    /// never a fresh browser load). Only the user's own click, from the
    /// page itself, GET, web addresses; never a server redirect.
    /// `target=_blank` links come through createWebViewWith instead.
    private func opensClickedLinkInNewTab(_ action: WKNavigationAction, in tab: Tab, webView: WKWebView) -> Bool {
        guard action.navigationType == .linkActivated else { return false }
        let flags = action.modifierFlags
        guard case .newTab(let foreground) = LinkClick.disposition(command: flags.contains(.command), shift: flags.contains(.shift),
                                                                  control: flags.contains(.control), button: action.buttonNumber,
                                                                  switchToNewTabs: Self.switchesToNewTabs),
              WKNavigationAction.instancesRespond(to: NSSelectorFromString("_isRedirect")) else { return false }
        let userClick = PopupBlocker.hasGestureFlag && PopupBlocker.isUserInitiated(action)
        // KVC: WebKit can hand us a nil sourceFrame despite the non-optional type.
        let source = action.value(forKey: "sourceFrame") as? WKFrameInfo
        let isRedirect = (action.value(forKey: "_isRedirect") as? Bool) ?? true
        guard LinkClick.canOpenInNewTab(userClick: userClick, method: action.request.httpMethod,
                                        fromMainFrame: source?.isMainFrame == true, isRedirect: isRedirect,
                                        target: action.request.url),
              // <a download>: stays a download (the check below).
              !action.shouldPerformDownload,
              let url = action.request.url,
              takeModifierGesture(action) else { return false }
        PopupGate.userOpenedLink(now: ProcessInfo.processInfo.systemUptime, burst: &popupBurst)
        // rel=noreferrer, a referrer policy: the request has no Referer, nor will the tab's.
        reaskAsNewTab(url, foreground: foreground, noReferrer: action.request.value(forHTTPHeaderField: "Referer") == nil,
                      in: tab, webView: webView)
        return true
    }

    /// ⌥-click on a link: the linked file downloads (the `<a download>`
    /// path: the site's download consent, quarantine), the page stays, as
    /// in Safari. The same clicks as ⌘-click: the user's own, from the page
    /// itself, GET, web addresses, not a redirect; one per real click, so a
    /// page's synthetic ⌥-clicks inside it get no more downloads.
    /// ⌥ must really be down: a page's `altKey` click from inside a plain
    /// click (it carries that click's gesture) can't pick a file to save.
    /// Returns what to download: the link, or the link without click IDs
    /// (LinkTracking) when it's on the page's own origin; a cross-site link
    /// with click IDs loads as usual instead (where they are taken out),
    /// as a fetch by the browser would have more cookies than the click.
    func optionClickDownload(_ action: WKNavigationAction) -> URL? {
        guard action.navigationType == .linkActivated, Self.heldModifiers().contains(.option) else { return nil }
        let flags = action.modifierFlags
        guard LinkClick.downloads(command: flags.contains(.command), shift: flags.contains(.shift), control: flags.contains(.control),
                                  option: flags.contains(.option), button: action.buttonNumber),
              WKNavigationAction.instancesRespond(to: NSSelectorFromString("_isRedirect")),
              let url = action.request.url else { return nil }
        let userClick = PopupBlocker.hasGestureFlag && PopupBlocker.isUserInitiated(action)
        let source = action.value(forKey: "sourceFrame") as? WKFrameInfo
        let isRedirect = (action.value(forKey: "_isRedirect") as? Bool) ?? true
        guard LinkClick.canOpenInNewTab(userClick: userClick, method: action.request.httpMethod,
                                        fromMainFrame: source?.isMainFrame == true, isRedirect: isRedirect, target: url)
        else { return nil }
        var target = url
        if let cleaned = LinkTracking.clean(url), !exceptions.blocking.isOff(forPage: url) {
            guard let origin = source?.securityOrigin, Self.sameOrigin(origin, url) else { return nil }
            target = cleaned.url
        }
        return takeModifierGesture(action) ? target : nil
    }

    /// The modifier keys held right now (a seam for --linkclick-test).
    static var heldModifiers: () -> NSEvent.ModifierFlags = { NSEvent.modifierFlags }

    static func sameOrigin(_ origin: WKSecurityOrigin, _ url: URL) -> Bool {
        LinkClick.sameOrigin(scheme: origin.protocol, host: origin.host, port: origin.port, url)
    }

    /// One tab per real click: true the first time this user gesture asks
    /// for a modifier-click tab. A page's script dispatching ⌘-clicks from
    /// inside one real click shares that click's gesture, so it gets at
    /// most that one; each real ⌘-click is a new gesture.
    func takeModifierGesture(_ action: WKNavigationAction) -> Bool {
        guard let g = PopupBlocker.gesture(action), g !== lastModifierGesture else { return false }
        lastModifierGesture = g
        return true
    }

    /// Settings ▸ "Switch to new tabs right away", read at each click.
    static var switchesToNewTabs: Bool { BrowserSettings.switchToNewTabs(in: AppSettings.defaults) }

    /// The page's `window.open(url, '_blank', 'noopener')`, run in our
    /// isolated world; createWebViewWith recognizes it by `pendingLinkOpens`.
    /// `newWindow`: the new tab then moves to a window of its own.
    /// `onFail`: the page couldn't open it (its CSP sandbox, say).
    func reaskAsNewTab(_ url: URL, foreground: Bool, noReferrer: Bool, newWindow: Bool = false, in tab: Tab, webView: WKWebView,
                       onFail: (() -> Void)? = nil) {
        tab.pendingLinkOpens.append((url, foreground, newWindow))
        if tab.pendingLinkOpens.count > 8 { tab.pendingLinkOpens.removeFirst() }
        webView.callAsyncJavaScript("window.open(u, '_blank', f)",
                                    arguments: ["u": url.absoluteString, "f": noReferrer ? "noopener,noreferrer" : "noopener"],
                                    in: nil, in: Tab.agentWorld) { [weak tab] _ in
            // Not used (the page's CSP sandbox, say): nothing may inherit it.
            DispatchQueue.main.async {
                if let tab, let i = tab.pendingLinkOpens.firstIndex(where: { $0.url == url }) {
                    tab.pendingLinkOpens.remove(at: i)
                    onFail?()
                }
            }
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        // A file or link the user dropped on the page, which the page didn't
        // take: reopened by us (DropOpen.swift), never WebKit's own load.
        if navigationAction.targetFrame?.isMainFrame == true,
           let tab = tabs.first(where: { $0.liveWebView === webView }),
           let item = (webView as? BrowserWebView)?.takeDrop(for: navigationAction) {
            tab.mainFrameDecisions += 1 // supersedes a re-issue still waiting
            decisionHandler(.cancel)
            openDropped(item, in: tab, webView: webView)
            return
        }
        // file: only through Open File…'s own loads (OpenFile.swift).
        if navigationAction.request.url?.isFileURL == true {
            guard fileNavigationAllowed(navigationAction, in: webView) else { return decisionHandler(.cancel) }
        } else if navigationAction.targetFrame?.isMainFrame == true {
            // Another load went first: the file Open File… was loading is no longer expected.
            let tab = tabs.first(where: { $0.liveWebView === webView })
            tab?.expectedFile = nil
            tab?.sameFileJump = nil // nor does an earlier #fragment jump's guard apply
        }
        if navigationAction.targetFrame?.isMainFrame == true,
           let tab = tabs.first(where: { $0.liveWebView === webView }) {
            tab.mainFrameDecisions += 1
            // ⌘-click or middle click: a new tab, as in Safari and Chrome.
            // A pinned tab stays on its site: a link the user clicks to
            // another site opens in a new tab instead (Safari's rule).
            if opensClickedLinkInNewTab(navigationAction, in: tab, webView: webView)
                || opensPinnedLinkElsewhere(navigationAction, in: tab, webView: webView) {
                decisionHandler(.cancel)
                return
            }
            tab.pendingHTTPPrompt = nil // a newer navigation supersedes a queued question
            tab.pendingUserInfoPrompt = nil
            let request = navigationAction.request
            // `https://paypal.com@evil.com`: asks before the page loads (any
            // kind of navigation: typed, link, script, redirect).
            // The user's Continue covers only the very next decision.
            let approved = tab.approvedUserInfoURL
            tab.approvedUserInfoURL = nil
            if let target = request.url, approved != target,
               URLUserInfo.needsConfirmation(to: target, from: tab.committedURL) {
                let source = navigationAction.value(forKey: "sourceFrame") as? WKFrameInfo
                let typed = tab.typedAwaitingPolicy && tab.typedLoad != nil && source == nil
                tab.typedAwaitingPolicy = false
                decisionHandler(.cancel)
                // Refused without asking: a page's form POST (or other
                // non-GET), never replayed; and an embedded frame's (an ad
                // setting top.location): Continue re-issues from the main
                // frame, which would make the page the initiator and send its
                // SameSite=Strict cookies.
                let fromSubframe = source.map { !$0.isMainFrame } ?? false
                if typed || ((request.httpMethod ?? "GET").uppercased() == "GET" && !fromSubframe) {
                    askUserInfo(target, in: tab, typed: typed)
                } else {
                    tab.typedLoad = nil
                }
                return
            }
            let userResend = tab.userResend?.matches(Self.resubmissionKind(navigationAction.navigationType),
                                                    now: ProcessInfo.processInfo.systemUptime) ?? false
            // Our Back/Forward, to the very entry it went to (not where a page's popstate handler sent it on).
            let userHistoryToEntry = userResend && tab.userResend?.isFor(request.url) == true
            tab.userResend = nil
            // Sending a form again (reload, back/forward to a POST result)
            // waits for the user's "Send"; then this decision runs again.
            if tab.resubmitApproved {
                tab.resubmitApproved = false
            } else if FormResubmission.resends(Self.resubmissionKind(navigationAction.navigationType), method: request.httpMethod) {
                askResubmit(navigationAction, in: tab, webView: webView, userStarted: userResend, decisionHandler: decisionHandler)
                return
            }
            // A visit counts for history only if the user started it. Script
            // navigations, meta refreshes and reloads (.other/.reload) don't,
            // so a page can't loop through URLs to flood history or rig the
            // address bar's completion. (Script clicks still report
            // .linkActivated: History caps untyped pages per host for that.)
            // The result is bound to the navigation in didStartProvisional;
            // server redirects keep the navigation, so they keep its value.
            let userStarted: Set<WKNavigationType> = [.linkActivated, .backForward, .formSubmitted]
            // A swipe back/forward: nothing may wait behind a paced dialog answer.
            if navigationAction.navigationType == .backForward { tab.flushSuppressedDialogs() }
            // KVC: WebKit can hand us a nil sourceFrame despite the non-optional type.
            let source = navigationAction.value(forKey: "sourceFrame") as? WKFrameInfo
            // The typed load's own decision: the first main-frame one after
            // open() that no page frame started (a page's script navigation
            // already queued can't take it). Used up here, also by a typed
            // #fragment that never starts a load, so nothing later inherits it.
            let typedRequest = tab.typedAwaitingPolicy && tab.typedLoad != nil && source == nil
            if typedRequest { tab.typedAwaitingPolicy = false }
            // A link's clean re-issue counts as the link would have.
            let reissued = tab.pendingStrippedCountable && tab.pendingStripped?.url == request.url
            if reissued { tab.pendingStrippedCountable = false }
            let countable = userStarted.contains(navigationAction.navigationType) || typedRequest
                || tab.nextNavigationCountable || reissued
            tab.nextNavigationCountable = false
            // Stricter, for the permission question budget: the user's own
            // click or key press (WebKit's gesture flag; a script's a.click()
            // or location change has none), a typed address, our Back/Forward,
            // a click's clean re-issue, or what we flagged for the next load.
            // A server redirect is part of the navigation in flight and keeps
            // its standing (a typed https address redirected to http and
            // retried over https is still the user's).
            let serverRedirect = WKNavigationAction.instancesRespond(to: NSSelectorFromString("_isRedirect"))
                && (navigationAction.value(forKey: "_isRedirect") as? Bool) == true
            let byUser = typedRequest || reissued || tab.nextNavigationByUser
                || (serverRedirect && tab.visitNavigation?.byUser == true)
                || (userHistoryToEntry && navigationAction.navigationType == .backForward)
                || (PopupBlocker.hasGestureFlag && PopupBlocker.isUserInitiated(navigationAction))
            tab.nextNavigationByUser = false
            tab.navigationInitiator = (source == nil || source!.isMainFrame) ? nil : source!.securityOrigin.host
            // <a download>: becomes a download (consent + quarantine); the
            // page stays. Checked before the https retry, which would
            // otherwise turn it into a page load. An http link is fetched
            // over https (DownloadManager refuses plain http). ⌥-click: the same.
            if navigationAction.shouldPerformDownload {
                startLinkDownload(navigationAction, in: webView, decisionHandler: decisionHandler)
                return
            }
            if let file = optionClickDownload(navigationAction) {
                startLinkDownload(navigationAction, url: file, in: webView, decisionHandler: decisionHandler)
                return
            }
            if let url = request.url, let host = url.host?.lowercased() {
                switch exceptions.https.decide(url, upgrading: Set(tab.httpsAttempts.keys)) {
                case .allow: break
                case .upgrade(let secure):
                    decisionHandler(.cancel)
                    // A form POST is never re-sent behind the user's back.
                    guard HTTPSOnlyPolicy.canUpgradeSilently(method: request.httpMethod) else {
                        askHTTP(request, in: tab, httpsFailed: false)
                        return
                    }
                    // Retry over https before anything is sent in the clear.
                    tab.httpsAttempts[host] = request
                    tab.nextNavigationCountable = countable
                    tab.nextNavigationByUser = byUser
                    var secure = secure
                    // ?fbclid=, ?gclid=, …: out in the same step (LinkTrackingNav).
                    if let cleaned = LinkTracking.clean(secure), !exceptions.blocking.isOff(forPage: secure) {
                        secure = cleaned.url
                        tab.pendingStripped = cleaned
                    } else if let stripped = tab.pendingStripped, stripped.url == url {
                        // Cleaned by open() as http: Site Info follows it to https.
                        tab.pendingStripped = LinkTracking.Cleaned(url: secure, removed: stripped.removed)
                    }
                    var secureRequest = request
                    secureRequest.url = secure
                    // Passed the user-name check above: its https twin doesn't ask again.
                    if URLUserInfo.has(url) { tab.approvedUserInfoURL = secure }
                    let retry = webView.load(secureRequest)
                    // A typed address keeps its "typed" standing over https.
                    if typedRequest {
                        tab.typedLoad = retry
                        tab.typedAwaitingPolicy = true
                    }
                    return
                case .ask:
                    // https bounced back to http (downgrade redirect).
                    decisionHandler(.cancel)
                    let original = tab.httpsAttempts.removeValue(forKey: host) ?? request
                    askHTTP(original, in: tab, httpsFailed: true)
                    return
                }
            }
            // ?fbclid=, ?gclid=, …: the same page without them (LinkTrackingNav).
            let allowAsUsual = { [weak tab] in
                if let tab {
                    tab.lastNavigationWasPost = request.httpMethod?.uppercased() == "POST"
                    tab.pendingVisit = (countable, tab.lastNavigationWasPost, byUser)
                    if request.url?.scheme?.lowercased() != "about" { tab.showsStartPage = false }
                }
                decisionHandler(.allow)
            }
            if cleanTrackingIfNeeded(navigationAction, in: tab, webView: webView, source: source, countable: countable,
                                     allowAsUsual: allowAsUsual, decisionHandler: decisionHandler) {
                return
            }
            allowAsUsual()
            return
        } else if navigationAction.shouldPerformDownload {
            // From an iframe: consent is asked for the iframe's own origin
            // (an ad frame can't ride on the page's permission).
            startLinkDownload(navigationAction, in: webView, decisionHandler: decisionHandler)
            return
        }
        decisionHandler(.allow)
    }

    /// The site a link download asks about: the frame that has the link. A
    /// frame with no host (sandboxed, data:, about:) gets "": it always asks
    /// and never rides on the page's consent (an ad can nest such a frame).
    func downloadSite(_ navigationAction: WKNavigationAction, in webView: WKWebView) -> String {
        (navigationAction.value(forKey: "sourceFrame") as? WKFrameInfo)?.securityOrigin.host ?? ""
    }

    /// `<a download>` from any frame. An http link is fetched over https
    /// (DownloadManager refuses plain http); otherwise WebKit downloads it.
    /// `url`: what to fetch instead of the link as written (an ⌥-click's
    /// link without its click IDs).
    func startLinkDownload(_ navigationAction: WKNavigationAction, url override: URL? = nil, in webView: WKWebView,
                           decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        var request = navigationAction.request
        let changed = override != nil && override != request.url
        if let override { request.url = override }
        guard let url = request.url else { decisionHandler(.cancel); return }
        let secure: URL
        switch exceptions.https.decide(url, upgrading: []) {
        case .upgrade(let s): secure = s
        default:
            guard changed else { decisionHandler(.download); return }
            secure = url
        }
        decisionHandler(.cancel)
        let site = downloadSite(navigationAction, in: webView)
        var secureRequest = request
        secureRequest.url = secure
        let store = exceptions
        webView.startDownload(using: secureRequest) { download in
            DownloadManager.shared.track(download, site: site, webView: webView, exceptions: store)
        }
    }

    /// A response the browser can't display, or one the server marks as an
    /// attachment, is downloaded instead of shown.
    static func shouldDownload(_ response: WKNavigationResponse) -> Bool {
        if !response.canShowMIMEType { return true }
        let disposition = (response.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition") ?? ""
        return disposition.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("attachment")
    }

    /// `<a download>`: consent belongs to the frame that has the link.
    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        DownloadManager.shared.track(download, site: downloadSite(navigationAction, in: webView), webView: webView, exceptions: exceptions)
    }

    /// A main-frame response that can't be shown (subframe ones are refused
    /// in decidePolicyFor). A typed address asks about the file's own site;
    /// a link asks about the page you were on, or the page that opened the tab.
    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        let tab = tabs.first { $0.liveWebView === webView }
        let fileHost = navigationResponse.response.url?.host
        let typed = tab?.visitNavigation?.typed ?? false
        // An iframe that sent the whole tab to a file is asked about itself.
        let site = typed ? fileHost : (tab?.navigationInitiator ?? tab?.committedURL?.host ?? tab?.openerHost ?? fileHost)
        tab?.navigationInitiator = nil
        // This main-frame navigation ended as a download: its history state goes.
        tab?.visitNavigation = nil
        DownloadManager.shared.track(download, site: site ?? "", webView: webView, exceptions: exceptions)
    }

    /// An https attempt we made in place of http answered with a status that
    /// means its HTTPS is broken (421, 525, 526): treat it as a failed attempt.
    /// Ordinary errors (404, 401, 503…) are shown as the site sent them.
    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        if navigationResponse.isForMainFrame,
           let http = navigationResponse.response as? HTTPURLResponse, HTTPSOnlyPolicy.isBrokenHTTPSStatus(http.statusCode),
           let url = http.url, url.scheme?.lowercased() == "https", let host = url.host?.lowercased(),
           let tab = tabs.first(where: { $0.liveWebView === webView }),
           let original = tab.httpsAttempts.removeValue(forKey: host) {
            decisionHandler(.cancel)
            askHTTP(original, in: tab, httpsFailed: true)
            return
        }
        guard Self.shouldDownload(navigationResponse) else { decisionHandler(.allow); return }
        // An iframe pointed at a file is not a download (no silent drive-by
        // files from embedded frames); <a download> inside a frame still works.
        decisionHandler(navigationResponse.isForMainFrame ? .download : .cancel)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        guard let tab = tabs.first(where: { $0.liveWebView === webView }), let navigation else { return }
        let pending = tab.pendingVisit
        let typed = tab.typedLoad != nil && tab.typedLoad === navigation
        // Any other load starting supersedes the typed one.
        if !typed { tab.typedLoad = nil }
        tab.typedAwaitingPolicy = false
        tab.visitNavigation = (navigation, (pending?.countable ?? false) || typed, pending?.post ?? false, typed,
                               (pending?.byUser ?? false) || typed)
        tab.pendingURL = webView.url
        dismissPageDialog(for: tab) // the page is leaving
        dismissResubmitQuestion(for: tab) // another load started: the question no longer applies
        tab.pendingVisit = nil
        fileJumpStartedLoad(in: tab, webView: webView) // a #fragment jump that became a load (OpenFile.swift)
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        guard let tab = tabs.first(where: { $0.liveWebView === webView }) else { return }
        tab.committedURL = webView.url
        if tab === current { hideLinkStatus() } // its link was on the page that left
        readerPageCommitted(tab)
        ZoomManager.shared.pageCommitted(in: tab)
        hiddenItemsPageCommitted(tab)
        tab.blockingCommitted()
        // A new page is up: crash panel, pending reload and fallbacks go.
        let hadPanel = tab.crashNotice != nil
        tab.pageCommitted()
        if hadPanel, tab === current { syncCrashPanel() }
        if tab === current {
            syncUnresponsiveBar() // a commit means the process answers
            sidebar.pageChanged() // what the agent read was the previous page
        }
        // A dialog from the old page never stays over the new one (a
        // cross-site load commits in a new process while the old one waits).
        dismissPageDialog(for: tab)
        // History: web pages only (History.key drops the rest), started by
        // the user, never the result of a form POST or our start page.
        // A commit we didn't see start (shouldn't happen) is not a visit and
        // keeps the conservative POST flag.
        let visit = tab.visitNavigation.flatMap { $0.navigation === navigation ? $0 : nil }
        // Only an address the user typed resets the dialog count and silence.
        if let typed = tab.typedLoad, typed === navigation {
            tab.dialogGate.userNavigated()
            tab.resubmitGate.userNavigated()
            tab.printGate.userNavigated()
            tab.media.userNavigated()
            tab.location.userNavigated()
            tab.crashRecovery.reset()
            tab.typedLoad = nil
        }
        // Camera, microphone and location questions: a new site gets a new
        // count only when the user went there (a page hopping through
        // throwaway sites keeps its count). A commit we didn't see start is not the user's.
        tab.media.committed(top: MediaSite.key(webView.url), byUser: visit?.byUser ?? false)
        // Only an address the user typed refills the tab's download-question
        // budget (a page reloading itself can't).
        if visit?.typed == true { DownloadManager.shared.pageChanged(in: webView) }
        tab.visitNavigation = nil
        tab.committedWasPost = visit?.post ?? tab.lastNavigationWasPost
        if mode.recordsHistory, let visit, visit.countable, !visit.post, !tab.showsStartPage {
            HistoryManager.shared.recordVisit(webView.url, title: webView.title, typed: visit.typed)
        }
        if tab === current {
            siteInfoPopover?.close()
            // New document: old highlights and counts no longer apply.
            if isFindOpen {
                findGeneration += 1
                findOverlay.current = []; findOverlay.others = []
                find.clear(); findBar.show(find)
            }
        }
        syncChrome()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        tabs.first(where: { $0.liveWebView === webView })?.httpsAttempts = [:]
        syncChrome()
        if isFindOpen, current?.liveWebView === webView { runFind(findBar.field.stringValue, reveal: false) }
        if let tab = tabs.first(where: { $0.liveWebView === webView }) { probeReader(tab, webView: webView); onFinishLoad?(tab) }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        tabs.first(where: { $0.liveWebView === webView })?.httpsAttempts = [:]
        syncChrome()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        // An https attempt we made in place of http ended. Always forget it
        // (also on Stop/cancel, so a later click tries https again); ask
        // before falling back only if plain http could plausibly work.
        // Only this navigation's own visit state is dropped (a cancelled older
        // load reports its failure after a newer one has started).
        if let tab = tabs.first(where: { $0.liveWebView === webView }), tab.visitNavigation?.navigation === navigation {
            tab.visitNavigation = nil
        }
        // A typed load that failed is over (its https retry, if any, is a new load).
        if let tab = tabs.first(where: { $0.liveWebView === webView }), let typed = tab.typedLoad, typed === navigation {
            tab.typedLoad = nil
        }
        if let tab = tabs.first(where: { $0.liveWebView === webView }),
           let failed = (error as NSError).userInfo[NSURLErrorFailingURLErrorKey] as? URL,
           failed.scheme?.lowercased() == "https", let host = failed.host?.lowercased(),
           let original = tab.httpsAttempts.removeValue(forKey: host),
           HTTPSOnly.shouldOfferHTTP(after: error) {
            askHTTP(original, in: tab, httpsFailed: true)
        }
        // A Reload Without Blocking that failed is not kept for a later load
        // (unless a newer load, already decided, is under way).
        if let tab = tabs.first(where: { $0.liveWebView === webView }), !webView.isLoading { tab.skipBlockingSite = nil }
        syncChrome()
        if let tab = tabs.first(where: { $0.liveWebView === webView }) { onFinishLoad?(tab) }
    }

    /// The page's WebContent process died (crash, or macOS reclaiming memory).
    /// A crashed page can't answer its dialog: that goes first. Then
    /// `CrashRecovery` decides: reload once, reload when selected, or show
    /// the crash panel (crashed again, or a form result).
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard let tab = tabs.first(where: { $0.liveWebView === webView }) else { return }
        Tab.postAudioChanged() // its sound stopped with its process
        if tab === current { hideLinkStatus() } // its page is gone
        dismissResubmitQuestion(for: tab) // the page it asked about is gone
        tab.unresponsive.becameResponsive()
        // The user stopped it (hung page): a panel, never an automatic reload,
        // however late this report comes — even after the panel's Reload
        // (stopEndPending lasts until this report or a new page commits).
        if tab.stoppedByUser || tab.stopEndPending {
            tab.stopEndPending = false
            tab.httpsAttempts = [:]
            showStopped(tab) // no-op if already shown, or after Reload
            return
        }
        dismissPageDialog(for: tab)
        tab.httpsAttempts = [:]
        tab.rememberCrashedPage()
        // "In front" = actually on screen: a minimized or hidden window's tab
        // waits (after a memory kill, reloading every window at once would
        // bring the pressure straight back).
        let onScreen = tab === current && isOnScreen
        let action = tab.crashRecovery.crashed(at: Date(), isFrontTab: onScreen, isPostResult: tab.committedWasPost)
        if CommandLine.arguments.contains("--crash-test") { print("crash-test: process ended -> \(action)") }
        switch action {
        case .reload:
            tab.recoverAfterCrash()
        case .sleep: tab.reloadOnSelect = true
        case .showPanel(let reason):
            tab.crashNotice = reason
            tab.reloadOnSelect = false
        }
        syncCrashPanel()
        syncUnresponsiveBar()
        syncChrome()
    }

    /// Shown, not minimized, app not hidden. (Not occlusion: a window behind
    /// another one, or on a sleeping display, still counts.)
    var isOnScreen: Bool {
        guard let window else { return false }
        return window.isVisible && !window.isMiniaturized && !NSApp.isHidden
    }

    /// The window is back from the Dock: a front tab whose process died meanwhile reloads now.
    func windowDidDeminiaturize(_ notification: Notification) {
        reloadCurrentIfCrashedWhileAway()
        askWaitingQuestionSoon()
    }

    /// A sheet went away: a question that waited behind it may come up.
    func windowDidEndSheet(_ notification: Notification) { askWaitingQuestionSoon() }

    /// The tab in front asks its waiting camera/microphone/location request,
    /// after the current turn (a sheet ending may start the next one).
    func askWaitingQuestionSoon() {
        DispatchQueue.main.async { [weak self] in
            guard let self, let tab = self.current, tab.hasWaitingQuestion, self.window?.attachedSheet == nil else { return }
            tab.askWaitingQuestion()
        }
    }

    func reloadCurrentIfCrashedWhileAway() {
        guard isOnScreen, let tab = current, tab.reloadOnSelect, tab.crashNotice == nil else { return }
        tab.reloadOnSelect = false
        tab.recoverAfterCrash()
    }

    func syncCrashPanel() {
        // Always re-placed: selecting a tab puts its web view on top.
        crashPanel.removeFromSuperview()
        // The share button greys out on a crashed or frozen page (and back).
        syncShareButton()
        if current?.crashNotice != nil, current?.readerHTML != nil { syncReader() } // the panel, not the article
        guard let tab = current, let reason = tab.crashNotice, let wv = tab.liveWebView else { return }
        crashPanel.show(reason, host: tab.committedURL?.host ?? tab.url?.host ?? "")
        crashPanel.reloadButton.target = self
        crashPanel.reloadButton.action = #selector(reloadCrashedPage(_:))
        do {
            crashPanel.translatesAutoresizingMaskIntoConstraints = false
            webContainer.addSubview(crashPanel, positioned: .above, relativeTo: wv)
            NSLayoutConstraint.activate([
                crashPanel.topAnchor.constraint(equalTo: webContainer.topAnchor),
                crashPanel.bottomAnchor.constraint(equalTo: webContainer.bottomAnchor),
                crashPanel.leadingAnchor.constraint(equalTo: webContainer.leadingAnchor),
                crashPanel.trailingAnchor.constraint(equalTo: webContainer.trailingAnchor),
            ])
        }
    }

    /// The crash panel's Reload. A form result is loaded again without the
    /// form (a plain GET of its address), never re-posted.
    @objc func reloadCrashedPage(_ sender: Any?) {
        guard let tab = current, let reason = tab.crashNotice else { return }
        tab.crashNotice = nil
        // The stopped process's end was already handled (report or backstop):
        // from here an ended process is a new crash, recovered as usual.
        if reason == .stopped { tab.stoppedByUser = false; tab.stopShown = false }
        syncCrashPanel()
        // A local file: loaded afresh with read access to it alone.
        if let url = tab.committedURL ?? tab.url, url.isFileURL {
            tab.load(url)
        } else if reason == .postResult || (reason == .stopped && tab.committedWasPost) || tab.committedURL == nil, let url = tab.committedURL ?? tab.url {
            tab.nextNavigationCountable = true
            tab.webView.load(URLRequest(url: url))
        } else {
            tab.webView.reload()
        }
    }

    // MARK: HTTPS-only

    /// Native sheet (a page can't draw or click it) before anything goes out
    /// over plain http. "Go Back" is the default; "Continue" re-sends the
    /// original request and allows http for that host until the app quits.
    /// `HTTPPromptGate` keeps a page from re-triggering it in a loop.
    func askHTTP(_ request: URLRequest, in tab: Tab, httpsFailed: Bool) {
        guard let window, let url = request.url, let host = url.host?.lowercased() else { return }
        guard tab.httpPromptGate.shouldAsk(host: host) else { // declined before: stays blocked
            tab.typedLoad = nil // this typed load ends here
            return
        }
        guard tab === current, window.attachedSheet == nil else { tab.pendingHTTPPrompt = request; return }
        tab.pendingHTTPPrompt = nil
        let alert = NSAlert()
        alert.alertStyle = .warning
        let risk = "Over HTTP, anyone on the network can read or change what you see and send, including passwords and forms."
        if httpsFailed {
            alert.messageText = "\(host) doesn't support a secure connection"
            alert.informativeText = "zerosoft browser tried HTTPS and it failed. \(risk)\n\n\(HostDisplay.displayString(url))"
        } else {
            alert.messageText = "Send this form to \(host) without encryption?"
            alert.informativeText = "The page wants to submit a form over HTTP. \(risk)\n\n\(HostDisplay.displayString(url))"
        }
        alert.addButton(withTitle: "Go Back")
        alert.addButton(withTitle: httpsFailed ? "Continue to HTTP Site" : "Send Unencrypted")
        alert.buttons[1].hasDestructiveAction = true
        alert.beginSheetModal(for: window) { [weak self, weak tab] response in
            guard let self, let tab, self.tabs.contains(where: { $0 === tab }) else { return }
            if response == .alertSecondButtonReturn {
                exceptions.https.allowHTTP(for: host)
                tab.httpsAttempts = [:]
                tab.nextNavigationCountable = true // the user chose to go there
                // Not a refill of the permission budget: a page can send the
                // tab to one http host after another, and a plain-http page
                // can't ask for camera or location anyway.
                tab.nextNavigationByUser = false
                tab.flushSuppressedDialogs() // WebKit holds the load behind a waiting dialog
                // It passed the user-name check before it got here.
                if URLUserInfo.has(url) { tab.approvedUserInfoURL = url }
                tab.webView.load(request)
            } else {
                tab.httpPromptGate.declined(host: host)
                tab.typedLoad = nil
                tab.nextNavigationCountable = false
                tab.nextNavigationByUser = false
                if tab.url == nil { tab.load(nil) } // nothing to go back to: start page
            }
        }
    }

    // MARK: User names in addresses

    /// Native sheet (a page can't draw or click it) before a page with
    /// `user@` before its host opens: names the real site. "Go Back" is the
    /// default (Return, Escape). A background tab's question waits until the
    /// tab is selected; a page that keeps trying a site the user declined is
    /// refused without asking (only the user's own typing asks again).
    /// Continue on a typed address loads it as the user's; on a page's
    /// navigation the page itself navigates again, so the request keeps the
    /// page as its initiator (no SameSite=Strict cookies for a cross-site
    /// lure, unlike a browser-started load). Only GETs get here.
    func askUserInfo(_ url: URL, in tab: Tab, typed: Bool) {
        guard let window else { return }
        let host = url.host?.lowercased() ?? ""
        guard typed || tab.userInfoPromptGate.shouldAsk(host: host) else {
            tab.typedLoad = nil
            return
        }
        guard tab === current, window.attachedSheet == nil else { tab.pendingUserInfoPrompt = (url, typed); return }
        tab.pendingUserInfoPrompt = nil
        let page = tab.liveWebView
        let q = URLUserInfo.question(for: url)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = q.title
        alert.informativeText = q.detail + "\n\n" + HostDisplay.displayString(url)
        let back = alert.addButton(withTitle: "Go Back")
        let go = alert.addButton(withTitle: "Continue to \(PopupGate.host(URLUserInfo.displayHost(url) ?? host))")
        go.hasDestructiveAction = true
        // Escape is Go Back too (the first button here, not the helper's default second).
        let escape = SheetKeys.escapeCancels(alert, on: window, with: .alertFirstButtonReturn)
        userInfoAlertForTest = alert
        userInfoQuestionTab = tab
        alert.beginSheetModal(for: window) { [weak self, weak tab] response in
            SheetKeys.remove(escape)
            self?.userInfoAlertForTest = nil
            self?.userInfoQuestionTab = nil
            guard let self, let tab, self.tabs.contains(where: { $0 === tab }) else { return }
            // Anything the page tried while the sheet was up is dropped, not asked later.
            tab.pendingUserInfoPrompt = nil
            switch response {
            case .alertSecondButtonReturn:
                tab.flushSuppressedDialogs() // WebKit holds the load behind a waiting dialog
                if typed {
                    if tab === self.current { self.open(url, typed: true, userInfoApproved: true) }
                } else if let page, tab.liveWebView === page {
                    tab.approvedUserInfoURL = url
                    page.callAsyncJavaScript("location.href = u", arguments: ["u": url.absoluteString],
                                             in: nil, in: Tab.agentWorld) { _ in }
                    // Unused approval (the page can't navigate, a beforeunload
                    // stayed): it lapses, so nothing later inherits it.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak tab] in
                        if tab?.approvedUserInfoURL == url { tab?.approvedUserInfoURL = nil }
                    }
                }
            case .alertFirstButtonReturn:
                if !typed { tab.userInfoPromptGate.declined(host: host) }
                tab.typedLoad = nil
                tab.nextNavigationCountable = false
                tab.nextNavigationByUser = false
                if tab.url == nil { tab.load(nil) } // nothing to go back to: start page
                if tab === self.current { self.address.reset(to: Self.addressText(for: tab)); self.syncChrome() }
            case .abort where !typed:
                // Taken away by the page's own next load: counts as a
                // decline, so a page can't flash the sheet up again and again.
                tab.userInfoPromptGate.declined(host: host)
                tab.typedLoad = nil
                tab.nextNavigationCountable = false
                tab.nextNavigationByUser = false
                if tab.url == nil { tab.load(nil) } // nothing to go back to: start page
                if tab === self.current { self.address.reset(to: Self.addressText(for: tab)); self.syncChrome() }
            default:
                break // taken away (the tab closed or moved on): neither answer
            }
        }
        // NSAlert assigns key equivalents while laying out: Return is Go Back,
        // Continue has no key.
        go.keyEquivalent = ""
        back.keyEquivalent = "\r"
        // A click meant for the page can't land on Continue as the sheet appears.
        go.isEnabled = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak go] in go?.isEnabled = true }
    }

    /// Takes the user-name question away when its page moves on, crashes,
    /// goes to the background or closes: neither Continue nor a decline.
    func dismissUserInfoQuestion(for tab: Tab) {
        tab.pendingUserInfoPrompt = nil
        guard userInfoQuestionTab === tab, let alert = userInfoAlertForTest, let window,
              window.attachedSheet === alert.window else { return }
        window.endSheet(alert.window, returnCode: .abort)
    }

    /// The tab the user-name question on screen is about.
    private weak var userInfoQuestionTab: Tab?
    /// Test aid (--userinfo-test): the user-name question on screen, if any.
    private(set) var userInfoAlertForTest: NSAlert?

    // MARK: Sending a form again

    static func resubmissionKind(_ type: WKNavigationType) -> FormResubmission.Kind {
        switch type {
        case .formResubmitted: return .formResubmitted
        case .reload: return .reload
        case .backForward: return .backForward
        default: return .other
        }
    }

    /// Native sheet before a form is sent again (a page can't draw or click
    /// it). Cancel is the default (Return) and Escape; "Send Again" has no
    /// key. What can't be asked now is refused (`FormResubmissionGate`).
    func askResubmit(_ action: WKNavigationAction, in tab: Tab, webView: WKWebView, userStarted: Bool,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let canAsk = tab === current && window?.isVisible == true && window?.attachedSheet == nil && tab.pendingResubmit == nil
        guard tab.resubmitGate.decide(userStarted: userStarted, canAsk: canAsk) == .ask, let window else {
            decisionHandler(.cancel)
            return
        }
        tab.pendingResubmit = decisionHandler
        let host = action.request.url?.host ?? tab.committedURL?.host ?? "this site"
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Send this form to \(host) again?"
        alert.informativeText = "This page is the result of a form you sent. Opening it again sends the same information a second time, which can repeat what the site did, such as a purchase or a payment."
        let again = alert.addButton(withTitle: "Send Again")
        again.hasDestructiveAction = true
        let cancel = alert.addButton(withTitle: "Cancel")
        let escape = SheetKeys.escapeCancels(alert, on: window)
        resubmitAlertForTest = alert
        alert.beginSheetModal(for: window) { [weak self, weak tab] response in
            SheetKeys.remove(escape)
            self?.resubmitAlertForTest = nil
            guard let tab, let handler = tab.pendingResubmit else { return } // closed: already cancelled
            tab.pendingResubmit = nil
            let send = response == .alertFirstButtonReturn
            tab.resubmitGate.answered(send: send)
            guard send, let self, self.tabs.contains(where: { $0 === tab }), tab.liveWebView === webView else {
                handler(.cancel)
                return
            }
            tab.resubmitApproved = true
            self.webView(webView, decidePolicyFor: action, decisionHandler: handler)
        }
        // NSAlert assigns key equivalents while laying out: Return is Cancel.
        again.keyEquivalent = ""
        cancel.keyEquivalent = "\r"
    }

    /// Takes a tab's re-send question away (tab closing, another load
    /// started, its page crashed): the answer is "don't send".
    func dismissResubmitQuestion(for tab: Tab) {
        dismissUserInfoQuestion(for: tab) // same moments: the page it asked about moved on
        guard tab.pendingResubmit != nil else { return }
        if let alert = resubmitAlertForTest, let window, window.attachedSheet === alert.window {
            window.endSheet(alert.window, returnCode: .cancel) // its handler cancels
        }
        tab.cancelPendingResubmit() // if the sheet's handler hasn't run (yet)
    }

    /// Test aid (--form-test): the re-send question on screen, if any.
    private(set) var resubmitAlertForTest: NSAlert?
    /// Test aid: the location question on screen (`Geolocation.swift`).
    var locationAlertForTest: NSAlert?

    /// Set by the app delegate to release this controller once it closes.
    var onClose: ((BrowserWindowController) -> Void)?

    func windowWillClose(_ notification: Notification) {
        // Captured before its tabs go: Reopen Closed Window brings it back.
        if let closed = closedWindowSnapshot() { (NSApp.delegate as? AppDelegate)?.closedWindows.push(closed) }
        let session = SessionManager.shared
        // Private windows never count: they are not in the session.
        let isLastWindow = !session.savedWindows().contains { $0 !== self && !$0.tabs.isEmpty }
        // Last window: save it as it is (it comes back next launch). Otherwise
        // save at once without it, so a window closed on purpose stays closed.
        if isLastWindow { session.saveNow() }
        dismissPageDialog()
        endPagePrints(for: nil)
        tabs.forEach { $0.closeOutDialogs(otherTabPIDs: otherTabPIDs(excluding: $0)); $0.liveWebView?.removeFromSuperview() }
        tabs.removeAll()
        current = nil
        if !isLastWindow { session.saveNow() }
        // Its tabs' sound stops: the other windows' speakers recount.
        DispatchQueue.main.async { NotificationCenter.default.post(name: .tabAudioChanged, object: nil) }
        // A private window's downloads leave the list with it.
        if isPrivate { DownloadManager.shared.privateWindowClosed(exceptions) }
        DispatchQueue.main.async { [weak self] in if let self { self.onClose?(self) } }
    }

    // MARK: Tab suspension

    /// Suspends background tabs chosen by `policy`. Never the current tab.
    func suspendBackgroundTabs(_ trigger: SuspensionPolicy.Trigger, policy: SuspensionPolicy = TabSuspender.policy,
                               completion: ((Int) -> Void)? = nil) {
        let activities = tabs.enumerated().map { i, t in t.activity(id: i, isCurrent: t === current) }
        let ids = policy.tabsToSuspend(activities, now: Date(), trigger: trigger)
        let targets = ids.map { tabs[$0] }
        guard !targets.isEmpty else { completion?(0); return }
        var pending = targets.count, done = 0
        for tab in targets {
            // Re-checked after the async media/input checks: never sleep the current tab.
            tab.suspend(canSleep: { [weak self, weak tab] in
                guard let self, let tab else { return false }
                return tab !== self.current && self.tabs.contains { $0 === tab }
            }) { ok in
                if ok { done += 1 }
                pending -= 1
                if pending == 0 { completion?(done) }
            }
        }
    }

    @objc func suspendBackgroundTabsNow(_ sender: Any?) { suspendBackgroundTabs(.memoryPressure) }
}

/// A tab the address bar may offer, without keeping it alive.
struct WeakTabRef { weak var tab: Tab? }
