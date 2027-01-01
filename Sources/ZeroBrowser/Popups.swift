import AppKit
import BrowserCore
import WebKit

/// How we learn whether a popup came from a click. The sites the user allowed
/// are the window's (`BrowserWindowController.exceptions`).
enum PopupBlocker {
    /// WebKit's own flag on the navigation action ("processing a user
    /// gesture"). If a future WebKit drops it, we let WebKit block popups
    /// without a gesture itself (`javaScriptCanOpenWindowsAutomatically`
    /// off): no "blocked" list then, but still closed by default.
    static let hasGestureFlag = WKNavigationAction.instancesRespond(to: NSSelectorFromString("_isUserInitiated"))

    /// Value for `javaScriptCanOpenWindowsAutomatically`: on only when we
    /// can check the gesture ourselves (then every request reaches us).
    static var letsWebKitAsk: Bool { hasGestureFlag }

    /// The user gesture behind the action (`_WKUserInitiatedAction`): one
    /// object per real click, shared by everything a page's handlers do
    /// during it (synthetic clicks included). Nil without a gesture, or if
    /// a future WebKit drops the SPI (then ⌘-click opens no tabs of its own).
    static let hasGestureObject = WKNavigationAction.instancesRespond(to: NSSelectorFromString("_userInitiatedAction"))

    static func gesture(_ action: WKNavigationAction) -> AnyObject? {
        guard hasGestureObject, let g = action.value(forKey: "_userInitiatedAction") else { return nil }
        return g as AnyObject
    }

    static func isUserInitiated(_ action: WKNavigationAction) -> Bool {
        // Without the flag, WebKit already dropped requests without a gesture.
        guard hasGestureFlag else { return true }
        return (action.value(forKey: "_isUserInitiated") as? Bool) ?? false
    }
}

extension BrowserWindowController {
    /// window.open, target=_blank and form targets. Allowed popups become a
    /// tab next to the opener with a real web view (window.opener works, so
    /// "Sign in with…" and 3-D Secure popups can report back); blocked ones
    /// are listed under the toolbar's popup button.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard navigationAction.targetFrame == nil,
              let opener = tabs.first(where: { $0.liveWebView === webView }) else { return nil }
        let gesture = PopupBlocker.isUserInitiated(navigationAction)
        let site = opener.committedURL?.host?.lowercased() ?? ""
        // KVC: WebKit can hand us a nil sourceFrame despite the non-optional type.
        let source = navigationAction.value(forKey: "sourceFrame") as? WKFrameInfo
        let frameHost = source?.securityOrigin.host ?? ""
        // No source frame: treated as an unknown (opaque) subframe, never as the page.
        let fromSubframe = source.map { !$0.isMainFrame } ?? true
        let url = navigationAction.request.url
        // The exception is the page's: an ad frame on an allowed site still needs a click.
        let siteAllowed = exceptions.popups.isAllowed(site)
            && PopupGate.exceptionApplies(site: site, frameHost: fromSubframe ? frameHost : site)
        // A link the user clicked in a pinned tab, re-asked by us as the
        // page's window.open: the gate already let it through (one-shot).
        // Ours run with a gesture: a page's own window.open of the same
        // address from a timer can't take the entry (and keep an opener).
        let pendingIndex = (url == nil || fromSubframe || !gesture) ? nil : opener.pendingLinkOpens.firstIndex { $0.url == url }
        let pinnedLink = pendingIndex != nil
        let pending = pendingIndex.map { opener.pendingLinkOpens.remove(at: $0) }
        let pendingForeground = pending?.foreground ?? true
        // Open Link in New Window: a normal window's own new window (a
        // private window's tabs can't leave its store; its menu opens a new
        // private window instead, never through here).
        let toNewWindow = pending?.newWindow == true && !isPrivate
        // A target=_blank link the user ⌘-clicked or middle-clicked: the
        // tab they asked for, behind this one unless ⇧ is down. One per
        // real click (a page's synthetic ⌘-clicks share its gesture).
        let flags = navigationAction.modifierFlags
        let clickedIntoTab: Bool? = pinnedLink ? nil : {
            guard navigationAction.navigationType == .linkActivated, PopupBlocker.hasGestureFlag, gesture,
                  case .newTab(let fg) = LinkClick.disposition(command: flags.contains(.command), shift: flags.contains(.shift),
                                                               control: flags.contains(.control), button: navigationAction.buttonNumber,
                                                               switchToNewTabs: Self.switchesToNewTabs),
                  takeModifierGesture(navigationAction)
            else { return nil }
            return fg
        }()
        let decision: PopupGate.Decision
        if pinnedLink {
            decision = .allow(foreground: pendingForeground)
        } else if let fg = clickedIntoTab {
            PopupGate.userOpenedLink(now: ProcessInfo.processInfo.systemUptime, burst: &popupBurst)
            decision = .allow(foreground: fg)
        } else {
            decision = opener.popupGate.decide(userInitiated: gesture, siteAllowed: siteAllowed,
                                               now: ProcessInfo.processInfo.systemUptime, burst: &popupBurst)
        }
        guard case .allow(var foreground) = decision else {
            opener.popupGate.recordBlocked(url: url?.absoluteString ?? "", frameHost: frameHost, fromSubframe: fromSubframe)
            if opener === current { syncPopupButton() }
            return nil
        }
        // Without WebKit's gesture flag we only know WebKit let it through:
        // no focus change and no visit credit.
        let trusted = PopupBlocker.hasGestureFlag
        if !trusted { foreground = false }
        // Links opened one after another from the same tab line up in click
        // order after it (Safari, Chrome), not each right next to it.
        var index = tabs.firstIndex(where: { $0 === opener }).map { $0 + 1 }
        if let after = index, let last = opener.lastLinkTab, let i = tabs.firstIndex(where: { $0 === last }), i >= after {
            index = i + 1
        }
        // Rules still compiling (first second after launch): a plain tab
        // that waits for them, without an opener, rather than an unfiltered page.
        guard ContentBlocker.shared.isReady else {
            // Web addresses only: data:/javascript: never load as a page from here.
            if let url, ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
                let tab = makeTab(selecting: foreground && !toNewWindow, at: index, openedFrom: toNewWindow ? nil : opener,
                                  passingThrough: toNewWindow)
                tab.openedByPage = true
                tab.openerHost = frameHost
                if opener.isMuted { tab.setMuted(true) } // a page can't escape its mute through a new window
                tab.load(url)
                if toNewWindow { moveToNewWindow(tab) }
            }
            return nil
        }
        // Opened as a tab from a grouped tab: it joins that group (Chrome, Firefox).
        let tab = makeTab(selecting: foreground && !toNewWindow, at: index, popup: configuration,
                          openedFrom: toNewWindow ? nil : opener, passingThrough: toNewWindow)
        if !toNewWindow, navigationAction.navigationType == .linkActivated || pinnedLink { opener.lastLinkTab = tab }
        tab.openedByPage = true
        tab.opener = opener
        if opener.isMuted { tab.setMuted(true) } // a page can't escape its mute through a new window
        tab.openerSiteAtOpen = site
        // window.open popups talk to their opener (OAuth): both stay awake
        // for a while. Links (implicit noopener) don't keep anyone awake.
        if navigationAction.navigationType != .linkActivated && !pinnedLink {
            tab.linkedUntil = Date().addingTimeInterval(Tab.popupLinkLifetime)
            opener.popups.add(tab)
        }
        // A link the user clicked counts as a visit; a script's window.open doesn't.
        tab.nextNavigationCountable = pinnedLink || (trusted && gesture && navigationAction.navigationType == .linkActivated)
        // WebKit doesn't flag the new tab's own first load as clicked: link
        // tracking protection asks this instead (LinkTrackingNav).
        tab.openedByClick = pinnedLink || (trusted && gesture)
        // Downloads the new tab starts are asked about for its opener.
        tab.openerHost = frameHost
        // Once WebKit has the web view: the live tab moves to its own window
        // (if it can't, a beep, and it stays here as a background tab).
        if toNewWindow {
            DispatchQueue.main.async { [weak self, weak tab] in
                guard let self, let tab, self.tabs.contains(where: { $0 === tab }) else { return }
                self.moveToNewWindow(tab)
            }
        }
        return tab.liveWebView
    }

    /// window.close(): WebKit allows it only for windows a script opened; we
    /// also close only tabs a page opened, and go back to the opener.
    func webViewDidClose(_ webView: WKWebView) {
        guard let tab = tabs.first(where: { $0.liveWebView === webView }), tab.openedByPage, !tab.closing else { return }
        tab.closing = true
        // Back to the opener only if it still shows the site that opened the
        // popup: a popup that sent its opener elsewhere (tabnabbing) and
        // closed itself doesn't get that page put in front of the user.
        // `opener.location = …; window.close()` reaches us before the
        // opener's navigation starts, so decide a moment later, then check
        // both the committed page and the live URL (which follows a load in
        // flight). A same-site load (the usual "reload after sign-in") passes.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self, weak tab] in
            // The user may have typed an address in it meanwhile: then it stays.
            guard let self, let tab, tab.openedByPage, self.tabs.contains(where: { $0 === tab }) else { tab?.closing = false; return }
            let opener = tab.opener
            let unchanged = opener.map { o in
                let committed = o.committedURL?.host?.lowercased() ?? ""
                let live = o.liveWebView?.url?.host?.lowercased() ?? ""
                return committed == tab.openerSiteAtOpen && live == tab.openerSiteAtOpen
            } ?? false
            self.close(tab, returnTo: unchanged ? opener : nil, avoid: unchanged ? nil : opener)
        }
    }

    // MARK: Toolbar button and menu

    /// Shown when this page had popups blocked, or its site is allowed.
    func syncPopupButton() {
        guard let tab = current else { popupButton.isHidden = true; return }
        let site = tab.committedURL?.host?.lowercased() ?? ""
        let allowed = exceptions.popups.isAllowed(site)
        let count = tab.popupGate.blockedCount
        popupButton.isHidden = count == 0 && !allowed
        let symbol = count > 0 ? "macwindow.badge.plus" : "macwindow"
        popupButton.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Pop-ups")
        let blocked = count == 1 ? "Pop-up blocked" : "\(count) pop-ups blocked"
        let allowedText = "Pop-ups allowed for \(site)"
        popupButton.toolTip = count == 0 ? allowedText : allowed ? "\(blocked) (embedded frames). \(allowedText)" : blocked
        popupButton.setAccessibilityLabel(popupButton.toolTip)
    }

    @objc func showPopupMenu(_ sender: Any?) {
        guard let tab = current else { return }
        let menu = popupMenu(for: tab)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: popupButton.bounds.height + 4), in: popupButton)
    }

    /// The popup button's menu (also driven directly by --popup-test).
    func popupMenu(for tab: Tab) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let site = tab.committedURL?.host?.lowercased() ?? ""
        let gate = tab.popupGate
        if gate.blockedCount > 0 {
            let header = NSMenuItem(title: gate.blockedCount == 1 ? "Pop-up blocked" : "\(gate.blockedCount) pop-ups blocked",
                                    action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)
            for b in gate.blocked.reversed() {
                var title = "Open " + PopupGate.label(for: b.url)
                if b.fromSubframe {
                    title += b.frameHost.isEmpty ? " (from a sandboxed frame)"
                        : b.frameHost != site ? " (from \(PopupGate.host(b.frameHost, max: 40)))" : ""
                }
                let item = NSMenuItem(title: title, action: #selector(openBlockedPopup(_:)), keyEquivalent: "")
                item.toolTip = PopupGate.host(URLComponents(string: b.url)?.host ?? "")
                item.target = self
                item.tag = b.id
                item.isEnabled = b.canOpen
                if !b.canOpen { item.toolTip = "Only web addresses can be opened" }
                menu.addItem(item)
            }
            let hidden = gate.blockedCount - gate.blocked.count
            if hidden > 0 {
                let more = NSMenuItem(title: "and \(hidden) more", action: nil, keyEquivalent: "")
                more.isEnabled = false
                menu.addItem(more)
            }
        }
        if !site.isEmpty {
            if menu.numberOfItems > 0 { menu.addItem(.separator()) }
            let allowed = exceptions.popups.isAllowed(site)
            let item = NSMenuItem(title: allowed ? "Block Pop-ups from \(site)" : "Always Allow Pop-ups from \(site)",
                                  action: #selector(togglePopupException(_:)), keyEquivalent: "")
            item.target = self
            item.toolTip = allowed ? nil : "Until you quit. Pop-ups this site opens without a click open in the background."
            menu.addItem(item)
        }
        return menu
    }

    /// Opens a blocked popup the user picked: a plain new tab after the
    /// current one, with no opener (the user chose the address; the page
    /// gets no handle on it).
    @objc func openBlockedPopup(_ sender: NSMenuItem) {
        guard let tab = current, let entry = tab.popupGate.entry(id: sender.tag),
              entry.canOpen, let url = URL(string: entry.url) else { return }
        tab.popupGate.remove(id: entry.id)
        let index = tabs.firstIndex(where: { $0 === tab }).map { $0 + 1 }
        let new = makeTab(selecting: true, at: index)
        new.nextNavigationCountable = true
        new.openerHost = entry.frameHost
        // A `user@` address asks first, like one the user typed (the new tab is in front).
        if URLUserInfo.has(url), new === current { open(url, typed: false) } else { new.load(url) }
    }

    @objc func togglePopupException(_ sender: Any?) {
        guard let site = current?.committedURL?.host?.lowercased(), !site.isEmpty else { return }
        if exceptions.popups.isAllowed(site) { exceptions.popups.revoke(site) } else { exceptions.popups.allow(site) }
        syncPopupButton()
    }
}
