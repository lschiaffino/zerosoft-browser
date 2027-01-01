import AppKit
import BrowserCore
import WebKit

/// Test aid (`--media-test`): every decision is reported here, and a grant is
/// handed to WebKit as a deny, so tests never open a real device or a macOS
/// privacy prompt.
enum MediaTestHooks {
    static var onDecision: ((_ decision: String, _ frameSite: String, _ kind: String) -> Void)?
    static var neverGrant = false
    static var assumeActive = false
    /// Every `Tab.setCapture` call: (camera, microphone) targets.
    static var onSetCapture: ((Tab, CaptureState?, CaptureState?) -> Void)?
}

extension BrowserWindowController {
    // MARK: Camera and microphone (getUserMedia)

    /// See `MediaPermissionPolicy`. The question is a sheet on the asking tab;
    /// it goes away (refused, not remembered) when you switch tabs, close the
    /// tab or the page navigates, like a page dialog.
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        let kind: MediaRequestKind
        switch type {
        case .camera: kind = .camera
        case .microphone: kind = .microphone
        case .cameraAndMicrophone: kind = .cameraAndMicrophone
        @unknown default: kind = .cameraAndMicrophone
        }
        // The asking frame's own origin (not the top page's): an embedded
        // widget must be named and keyed as itself.
        let o = frame.securityOrigin
        handleMediaRequest(in: webView, scheme: o.protocol, host: o.host, port: o.port, kind: kind,
                           decisionHandler: decisionHandler)
    }

    /// The decision for one request from a frame of origin scheme://host:port
    /// in `webView`. `decisionHandler` is called exactly once.
    func handleMediaRequest(in webView: WKWebView, scheme: String, host: String, port: Int, kind: MediaRequestKind,
                            fullscreenLeftOn page: URL?? = nil,
                            decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        let frameSite = MediaSite.key(scheme: scheme, host: host, port: port)
        let finish: (Bool, String) -> Void = { grant, label in
            MediaTestHooks.onDecision?(label, frameSite, kind.label)
            decisionHandler(grant && !MediaTestHooks.neverGrant ? .grant : .deny)
        }
        guard let window, let tab = tabs.first(where: { $0.liveWebView === webView }) else { finish(false, "deny:noTab"); return }
        // Asked before full screen ended: the page must be the same one now
        // (one that navigated meanwhile would be named instead), and on screen.
        if let page {
            guard tab.committedURL == page else { finish(false, "deny:navigated"); return }
            guard !tab.isFullscreen else { finish(false, "deny:fullscreen"); return }
        }
        let topSite = MediaSite.key(tab.committedURL)
        tab.media.enter(top: topSite)
        let decision = MediaPermissionPolicy.decide(
            frameScheme: scheme, frameSite: frameSite, topSite: topSite, kind: kind,
            isFrontTab: tab === current && window.isVisible && !window.isMiniaturized,
            busy: window.attachedSheet != nil || pageDialog != nil,
            consent: exceptions.media, tab: tab.media)
        switch decision {
        case .grant: finish(true, "grant:remembered"); return
        case .deny(let reason):
            // Not now (background tab, another sheet): asked when the tab can show it.
            // Only one that could be asked then: one refused anyway is refused now.
            if MediaPermissionPolicy.waitsToAsk(reason), page == nil,
               case .deny(let later) = MediaPermissionPolicy.decide(
                   frameScheme: scheme, frameSite: frameSite, topSite: topSite, kind: kind, isFrontTab: true, busy: false,
                   consent: exceptions.media, tab: tab.media) {
                finish(false, "deny:\(later)"); return
            }
            if MediaPermissionPolicy.waitsToAsk(reason), page == nil,
               tab.waitToAsk(kind: kind.label, retry: { [weak self, weak webView] in
                   guard let self, let webView else { return finish(false, "deny:noTab") }
                   self.handleMediaRequest(in: webView, scheme: scheme, host: host, port: port, kind: kind,
                                           decisionHandler: decisionHandler)
               }, deny: { finish(false, "deny:\(reason)") }) {
                MediaTestHooks.onDecision?("wait:\(reason)", frameSite, kind.label)
                return
            }
            finish(false, "deny:\(reason)"); return
        case .ask: break
        }
        // A question from a full-screen page: full screen ends first, so it is
        // seen on the browser window that names the site (Firefox does the
        // same). Only when there is a question: a remembered answer keeps
        // full screen. Decided again after, as the tab may have changed.
        if tab.isFullscreen, page == nil {
            let asked = tab.committedURL
            tab.leaveFullscreen(before: .cameraOrMicrophone) { [weak self, weak webView] in
                guard let self, let webView else { return finish(false, "deny:noTab") }
                self.handleMediaRequest(in: webView, scheme: scheme, host: host, port: port, kind: kind,
                                        fullscreenLeftOn: .some(asked), decisionHandler: decisionHandler)
            }
            return
        }
        tab.media.didAsk()

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = MediaPermissionPolicy.title(frameSite: frameSite, topSite: topSite, kind: kind)
        let lasts = exceptions.isPrivate ? "until you close this private window" : "until you quit"
        alert.informativeText = "The site can \(kind.devices.contains(.camera) ? "see" : "hear") you while it has this page open. "
            + "Allow lasts \(lasts); Don\u{2019}t Allow lasts for this tab until you type an address."
        // "Don't Allow" is the default: a Return or a click the page times to
        // land as the sheet appears can't grant it. Allow starts disabled.
        let deny = alert.addButton(withTitle: "Don\u{2019}t Allow")
        let allow = alert.addButton(withTitle: "Allow")
        let arming = MediaAllowArming(button: allow, window: window)
        let store = exceptions
        let state = PageDialogState(tab: tab, sheet: alert.window)
        pageDialog = state
        alert.beginSheetModal(for: window) { [weak self, weak tab] response in
            arming.stop()
            if let self, self.pageDialog === state { self.pageDialog = nil }
            switch response {
            case .alertSecondButtonReturn:
                store.media.allow(frame: frameSite, top: topSite, kind: kind)
                finish(true, "grant:asked")
            case .alertFirstButtonReturn:
                tab?.media.refuse(frame: frameSite, top: topSite, kind: kind)
                finish(false, "deny:asked")
            default:
                // Dismissed by a tab switch, close or navigation: refused this
                // time, nothing remembered.
                finish(false, "deny:dismissed")
            }
        }
        // NSAlert assigns key equivalents while laying out: set ours after.
        deny.keyEquivalent = "\r"
        allow.keyEquivalent = ""
    }

    static let mediaAllowDelay: TimeInterval = 0.75
}

/// Keeps a sheet's Allow button disabled until the browser has been the
/// active app, with no click or key press, for `mediaAllowDelay`. A sheet
/// that came up behind another app, or under a page that keeps you clicking
/// the same spot, is never armed when the click lands.
final class MediaAllowArming {
    private weak var button: NSButton?
    private var timer: Timer?
    private var monitor: Any?
    private var calmSince: Date?

    init(button: NSButton, window: NSWindow) {
        self.button = button
        button.isEnabled = false
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] e in
            if let self, self.button?.isEnabled == false { self.calmSince = nil }
            return e
        }
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        tick()
    }

    private func tick() {
        guard let button, !button.isEnabled else { return stop() }
        // Test sessions have no active app; MediaTestHooks.assumeActive stands in.
        guard NSApp.isActive || MediaTestHooks.assumeActive else { calmSince = nil; return }
        let since = calmSince ?? Date()
        calmSince = since
        if Date().timeIntervalSince(since) >= BrowserWindowController.mediaAllowDelay { button.isEnabled = true; stop() }
    }

    func stop() {
        timer?.invalidate(); timer = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}
