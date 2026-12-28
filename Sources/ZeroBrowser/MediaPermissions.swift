import AppKit
import BrowserCore
import WebKit

/// Test aid (`--media-test`): every decision is reported here, and a grant is
/// handed to WebKit as a deny, so tests never open a real device or a macOS
/// privacy prompt.
enum MediaTestHooks {
    static var onDecision: ((_ decision: String, _ frameSite: String, _ kind: String) -> Void)?
    static var neverGrant = false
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
        handleMediaRequest(in: webView, scheme: origin.protocol, host: origin.host, port: origin.port, kind: kind,
                           decisionHandler: decisionHandler)
    }

    /// The decision for one request from a frame of origin scheme://host:port
    /// in `webView`. `decisionHandler` is called exactly once.
    func handleMediaRequest(in webView: WKWebView, scheme: String, host: String, port: Int, kind: MediaRequestKind,
                            decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        let frameSite = MediaSite.key(scheme: scheme, host: host, port: port)
        let finish: (Bool, String) -> Void = { grant, label in
            MediaTestHooks.onDecision?(label, frameSite, kind.label)
            decisionHandler(grant && !MediaTestHooks.neverGrant ? .grant : .deny)
        }
        guard let window, let tab = tabs.first(where: { $0.liveWebView === webView }) else { finish(false, "deny:noTab"); return }
        let topSite = MediaSite.key(tab.committedURL)
        let decision = MediaPermissionPolicy.decide(
            frameScheme: scheme, frameSite: frameSite, topSite: topSite, kind: kind,
            isFrontTab: tab === current && window.isVisible && !window.isMiniaturized,
            busy: window.attachedSheet != nil || pageDialog != nil,
            consent: exceptions.media, tab: tab.media)
        switch decision {
        case .grant: finish(true, "grant:remembered"); return
        case .deny(let reason): finish(false, "deny:\(reason)"); return
        case .ask: break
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
        allow.isEnabled = false
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.mediaAllowDelay) { allow.isEnabled = true }
        let store = exceptions
        let state = PageDialogState(tab: tab, sheet: alert.window)
        pageDialog = state
        alert.beginSheetModal(for: window) { [weak self, weak tab] response in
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
