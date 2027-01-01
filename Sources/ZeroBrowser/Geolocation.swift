import AppKit
import BrowserCore
import WebKit

/// Test aid (`--geo-test`): every decision is reported here, and a grant is
/// handed to WebKit as a deny, so tests never reach Location Services or a
/// macOS privacy prompt.
enum LocationTestHooks {
    static var onDecision: ((_ decision: String, _ frameSite: String) -> Void)?
    static var neverGrant = false
}

extension BrowserWindowController {
    // MARK: Location (navigator.geolocation)

    /// WebKit SPI (WKUIDelegatePrivate). Without it WebKit refuses every
    /// site without asking, so "use my location" never worked. See
    /// `LocationPermissionPolicy`.
    @objc(_webView:requestGeolocationPermissionForOrigin:initiatedByFrame:decisionHandler:)
    func webView(_ webView: WKWebView, requestGeolocationPermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        // The asking frame's own origin (not the top page's), as for the camera.
        let o = frame.securityOrigin
        handleLocationRequest(in: webView, scheme: o.protocol, host: o.host, port: o.port, decisionHandler: decisionHandler)
    }

    /// The decision for one request from a frame of origin scheme://host:port
    /// in `webView`. `decisionHandler` is called exactly once.
    func handleLocationRequest(in webView: WKWebView, scheme: String, host: String, port: Int,
                               fullscreenLeftOn page: URL?? = nil,
                               decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        let frameSite = MediaSite.key(scheme: scheme, host: host, port: port)
        let finish: (Bool, String) -> Void = { grant, label in
            LocationTestHooks.onDecision?(label, frameSite)
            decisionHandler(grant && !LocationTestHooks.neverGrant ? .grant : .deny)
        }
        guard let window, let tab = tabs.first(where: { $0.liveWebView === webView }) else { finish(false, "deny:noTab"); return }
        // Asked before full screen ended: still the same page, and on screen.
        if let page {
            guard tab.committedURL == page else { finish(false, "deny:navigated"); return }
            guard !tab.isFullscreen else { finish(false, "deny:fullscreen"); return }
        }
        let topSite = MediaSite.key(tab.committedURL)
        let decision = LocationPermissionPolicy.decide(
            frameScheme: scheme, frameSite: frameSite, topSite: topSite,
            isFrontTab: tab === current && window.isVisible && !window.isMiniaturized,
            busy: window.attachedSheet != nil || pageDialog != nil,
            consent: exceptions.location, tab: tab.location, questions: tab.media, thisPage: tab.pageLocation)
        switch decision {
        case .grant:
            let once = !exceptions.location.isAllowed(frame: frameSite, top: topSite)
            finish(true, once ? "grant:thisPage" : "grant:remembered"); return
        case .deny(let reason):
            // Not now (background tab, another sheet): asked when the tab can show it.
            // Only one that could be asked then: one refused anyway is refused now.
            if MediaPermissionPolicy.waitsToAsk(reason), page == nil,
               case .deny(let later) = LocationPermissionPolicy.decide(
                   frameScheme: scheme, frameSite: frameSite, topSite: topSite, isFrontTab: true, busy: false,
                   consent: exceptions.location, tab: tab.location, questions: tab.media, thisPage: tab.pageLocation) {
                finish(false, "deny:\(later)"); return
            }
            if MediaPermissionPolicy.waitsToAsk(reason), page == nil,
               tab.waitToAsk(kind: "location", retry: { [weak self, weak webView] in
                   guard let self, let webView else { return finish(false, "deny:noTab") }
                   self.handleLocationRequest(in: webView, scheme: scheme, host: host, port: port,
                                              decisionHandler: decisionHandler)
               }, deny: { finish(false, "deny:\(reason)") }) {
                LocationTestHooks.onDecision?("wait:\(reason)", frameSite)
                return
            }
            finish(false, "deny:\(reason)"); return
        case .ask: break
        }
        // From a full-screen page: full screen ends first (#118), then ask again.
        if tab.isFullscreen, page == nil {
            let asked = tab.committedURL
            tab.leaveFullscreen(before: .location) { [weak self, weak webView] in
                guard let self, let webView else { return finish(false, "deny:noTab") }
                self.handleLocationRequest(in: webView, scheme: scheme, host: host, port: port,
                                           fullscreenLeftOn: .some(asked), decisionHandler: decisionHandler)
            }
            return
        }
        tab.media.didAsk() // one budget for camera, microphone and location questions

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = LocationPermissionPolicy.title(frameSite: frameSite, topSite: topSite)
        alert.informativeText = LocationPermissionPolicy.detail(isPrivate: exceptions.isPrivate)
        // "Don't Allow" is the default; both Allows start disabled (MediaAllowArming).
        let buttons = Self.addPermissionButtons(to: alert)
        let arming = MediaAllowArming(buttons: Array(buttons.dropFirst()), window: window)
        let store = exceptions
        let state = PageDialogState(tab: tab, sheet: alert.window)
        let generation = tab.pageGeneration
        pageDialog = state
        locationAlertForTest = alert
        alert.beginSheetModal(for: window) { [weak self, weak tab] response in
            arming.stop()
            if let self, self.pageDialog === state { self.pageDialog = nil }
            self?.locationAlertForTest = nil
            switch MediaPermissionPolicy.Answer.forResponse(response.rawValue) {
            case .allow:
                store.location.allow(frame: frameSite, top: topSite)
                finish(true, "grant:asked")
            case .allowThisTime:
                guard let tab, tab.pageGeneration == generation else { return finish(false, "deny:navigated") }
                tab.pageLocation.allow(frame: frameSite, top: topSite)
                finish(true, "grant:once")
            case .dontAllow:
                tab?.location.refuse(frame: frameSite, top: topSite)
                finish(false, "deny:asked")
            case nil:
                // Dismissed by a tab switch, close or navigation: refused this
                // time, nothing remembered.
                finish(false, "deny:dismissed")
            }
        }
        Self.setPermissionKeys(buttons)
    }

    /// Forgets location grants for frames on `top` in this window's set and
    /// opens the live tabs showing that site there again: WebKit keeps a
    /// page's grant (and a `watchPosition`) for as long as the page lives, so
    /// the page must be replaced. A fresh GET, not `reload()`: a reload of a
    /// form result goes to the resend question, where Cancel would keep the
    /// old page. If no new page commits within `locationStopSeconds` (the
    /// load failed, offline), its web content process is ended.
    func stopAllowingLocation(onTop top: String) {
        guard !top.isEmpty else { return }
        siteInfoPopoverClose()
        exceptions.location.revoke(onTop: top)
        let windows = (NSApp.delegate as? AppDelegate)?.windows ?? [self]
        for wc in windows where wc.exceptions === exceptions {
            for t in wc.tabs where MediaSite.key(t.committedURL) == top { t.pageLocation.revoke(onTop: top) }
            for t in wc.tabs where t.liveWebView != nil && MediaSite.key(t.committedURL) == top {
                guard let wv = t.liveWebView, let url = t.committedURL else { continue }
                let generation = t.pageGeneration
                wv.load(URLRequest(url: url))
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.locationStopSeconds) { [weak t, weak wv] in
                    guard let t, let wv, t.liveWebView === wv, t.pageGeneration == generation else { return }
                    let kill = NSSelectorFromString("_killWebContentProcessAndResetState")
                    if wv.responds(to: kill) { wv.perform(kill) }
                }
            }
        }
        syncChrome()
    }

    static let locationStopSeconds: TimeInterval = 5
}
