import AppKit
import BrowserCore
import WebKit

/// Link tracking protection (BrowserCore `LinkTracking`): a main-frame GET
/// to an address with `fbclid`, `gclid`, … is cancelled and the same page is
/// opened without them, before anything reaches the server.
///
/// The cleaned load must not be *more* privileged than the one it replaces:
/// a page's link re-issued as a browser-started load would carry the site's
/// SameSite=Strict cookies (an attacker's `bank.example/send?…&fbclid=1`
/// would act as if typed). So:
/// - an address the browser opens itself (`open()`: typed, a suggestion, a
///   bookmark) is cleaned before it is loaded, and so is the https-only
///   retry of an http address (already a browser load before this);
/// - a page's navigation is re-issued by `location.assign` in this tab's main
///   frame, run in our isolated world, only when that document's origin is the
///   origin that started the navigation, or opaque (a new tab's blank page
///   with `noopener`: a cross-site start, never more cookies). Otherwise (an
///   ad frame steering the top page, an unknown start) the load goes ahead
///   unchanged. A server redirect is re-issued only from an opaque document
///   (its chain may have crossed sites; the page's own origin would undo that);
/// - only for a navigation the user's click started: WebKit runs our scripts
///   with a user gesture, which must never hand a page that had none a
///   "click" (pop-ups, full screen). Script navigations go as written;
/// - never for a #fragment jump within the page on screen (a scroll).
/// The check and the re-issue run in one script, so the document can't
/// change between them. A page that doesn't answer within `checkTimeout`
/// (frozen, in `print()`) gets its load unchanged rather than never.
extension BrowserWindowController {
    static let linkTrackingCheckTimeout: TimeInterval = 1

    /// "https://host:port" as `self.origin` writes it; "null" for an opaque origin.
    static func serializedOrigin(_ o: WKSecurityOrigin) -> String {
        guard !o.protocol.isEmpty, !o.host.isEmpty else { return "null" }
        let host = o.host.contains(":") ? "[\(o.host)]" : o.host
        return "\(o.protocol)://\(host)" + (o.port != 0 ? ":\(o.port)" : "")
    }

    /// True when the navigation was taken over: the handler is answered
    /// here, now or once the page has answered; `allowAsUsual` is what the
    /// caller would have done to let it go (its bookkeeping and `.allow`).
    func cleanTrackingIfNeeded(_ action: WKNavigationAction, in tab: Tab, webView: WKWebView,
                               source: WKFrameInfo?, countable: Bool,
                               allowAsUsual: @escaping () -> Void,
                               decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) -> Bool {
        let request = action.request
        let skipTypes: Set<WKNavigationType> = [.formSubmitted, .formResubmitted, .reload, .backForward]
        guard let url = request.url, let cleaned = LinkTracking.clean(url),
              LinkTracking.applies(method: request.httpMethod, isFormOrReloadOrHistory: skipTypes.contains(action.navigationType)),
              request.httpBody == nil, request.httpBodyStream == nil,
              !LinkTracking.isFragmentOnly(url, from: webView.url),
              // Only what the user's click started (see above), or the first
              // load of a tab a click opened (WebKit doesn't flag that one).
              PopupBlocker.hasGestureFlag,
              PopupBlocker.isUserInitiated(action) || (tab.openedByClick && tab.committedURL == nil),
              // The user turned blocking off for the site: the site gets its address as written.
              !exceptions.blocking.isOff(forPage: url),
              // No frame named (WebKit can hand us nil): never made a browser load.
              let source else { return false }
        // A server redirect: the chain may have gone through another site
        // (bank → evil → bank?…&fbclid), so re-issuing it from the page's own
        // document would make it same-origin. Only an opaque document (a new
        // tab's blank page with noopener) re-issues it: cross-site to all.
        // Without the SPI, every navigation is taken as a redirect.
        let isRedirect = !WKNavigationAction.instancesRespond(to: NSSelectorFromString("_isRedirect"))
            || (action.value(forKey: "_isRedirect") as? Bool) != false
        // An opaque origin ("null": sandboxed, the start page) matches only an opaque document.
        let origin = isRedirect ? "null" : Self.serializedOrigin(source.securityOrigin)
        let script = """
        const same = self.origin === o || self.origin === "null";
        if (same && go) { location.assign(u); }
        return same;
        """
        var answered = false
        let answer: (WKNavigationActionPolicy) -> Void = { policy in
            guard !answered else { return }
            answered = true
            if policy == .allow { allowAsUsual() } else { decisionHandler(policy) }
        }
        let decision = tab.mainFrameDecisions
        // First ask (without leaving), while the load waits: an answer of
        // "not the same document" lets the original load go on untouched.
        webView.callAsyncJavaScript(script, arguments: ["o": origin, "u": cleaned.url.absoluteString, "go": false],
                                    in: nil, in: Tab.agentWorld) { [weak tab, weak webView] result in
            guard !answered else { return }
            guard let tab, let webView, tab.liveWebView === webView else { return answer(.cancel) }
            // A newer navigation (typed, another click) came meanwhile: it
            // wins; this one neither loads nor is re-issued over it.
            guard tab.mainFrameDecisions == decision else { return answer(.cancel) }
            guard case .success(let value) = result, (value as? Bool) == true,
                  // A site that redirects its clean address back to the tracked one.
                  tab.strippingLoopGuard.shouldClean(url, now: ProcessInfo.processInfo.systemUptime) else { return answer(.allow) }
            answer(.cancel)
            tab.pendingStripped = cleaned
            tab.pendingStrippedCountable = countable
            let approves = URLUserInfo.has(url)
            if approves { tab.approvedUserInfoURL = cleaned.url }
            webView.callAsyncJavaScript(script, arguments: ["o": origin, "u": cleaned.url.absoluteString, "go": true],
                                        in: nil, in: Tab.agentWorld) { [weak tab] result in
                // Not re-issued after all (the document changed): nothing loads, nothing leaks.
                if case .success(let v) = result, (v as? Bool) == true { return }
                guard let tab else { return }
                if tab.pendingStripped == cleaned { tab.pendingStripped = nil; tab.pendingStrippedCountable = false }
                if approves, tab.approvedUserInfoURL == cleaned.url { tab.approvedUserInfoURL = nil }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.linkTrackingCheckTimeout) { answer(.allow) }
        return true
    }
}
