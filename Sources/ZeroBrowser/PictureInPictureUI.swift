import AppKit
import BrowserCore
import WebKit

/// Picture in Picture: the page's own player button (`requestPictureInPicture`,
/// WebKit still needs a click) and View ▸ Picture in Picture, which puts the
/// page's main video in the floating window, or brings it back.
extension Tab {
    /// WebKit SPI on `WKPreferences` (public only on iOS:
    /// `WKWebViewConfiguration.allowsPictureInPictureMediaPlayback`). Off by
    /// default in a Mac app's web view, where every video then reports that
    /// it can't do Picture in Picture.
    static let pictureInPictureSetter = NSSelectorFromString("_setAllowsPictureInPictureMediaPlayback:")
    /// WebKit SPI: `callAsyncJavaScript` without the user gesture the public
    /// one forces on every call.
    static let callWithoutGesture = NSSelectorFromString("_callAsyncJavaScript:arguments:inFrame:inContentWorld:completionHandler:")
    static let canPictureInPicture: Bool = {
        WKPreferences().responds(to: pictureInPictureSetter) && WKWebView.instancesRespond(to: callWithoutGesture)
    }()

    static func allowPictureInPicture(in preferences: WKPreferences) {
        guard preferences.responds(to: pictureInPictureSetter) else { return }
        typealias Setter = @convention(c) (AnyObject, Selector, Bool) -> Void
        unsafeBitCast(preferences.method(for: pictureInPictureSetter), to: Setter.self)(preferences, pictureInPictureSetter, true)
    }

    /// WebKit SPI: the page's main media (the one WebKit shows controls for,
    /// typically a video with sound, an embedded player's too) is in Picture
    /// in Picture. It stays false for others (a muted or silent video), which
    /// the page probe in `Tab.keepsAwakeJS` sees instead, in the top document.
    static func isPictureInPictureActive(_ wv: WKWebView) -> Bool {
        let key = NSSelectorFromString("_isPictureInPictureActive")
        guard wv.responds(to: key) else { return false }
        typealias Getter = @convention(c) (AnyObject, Selector) -> Bool
        return unsafeBitCast(wv.method(for: key), to: Getter.self)(wv, key)
    }

    /// Runs `script` as an async function in the isolated agent world of the
    /// main frame, without a user gesture: the page gets no "click" to spend
    /// on pop-ups or full screen.
    static func callWithoutUserGesture(_ wv: WKWebView, _ script: String, _ args: [String: Any],
                                               completion: @escaping (Any?) -> Void) {
        guard wv.responds(to: callWithoutGesture) else { return completion(nil) }
        typealias Call = @convention(c) (AnyObject, Selector, NSString, NSDictionary, WKFrameInfo?, WKContentWorld,
                                         @escaping @convention(block) (Any?, Error?) -> Void) -> Void
        unsafeBitCast(wv.method(for: callWithoutGesture), to: Call.self)(
            wv, callWithoutGesture, script as NSString, args as NSDictionary, nil, Tab.agentWorld) { value, error in
            completion(error == nil ? value : nil)
        }
    }

    /// Enters Picture in Picture with the page's main video (a playing one
    /// first, else the largest on screen), or leaves it if a video of this
    /// page is in it. Runs in the isolated agent world: the page can't
    /// change the script, and it only reads the page's videos. Listing and
    /// leaving run without a user gesture; only the request itself has one
    /// (WebKit requires it), and it is made only for the video chosen, in the
    /// same document that was listed.
    func togglePictureInPicture(completion: @escaping (PictureInPicture.Outcome) -> Void) {
        guard let wv = liveWebView, Self.canPictureInPicture else { return completion(.failed) }
        Self.callWithoutUserGesture(wv, PictureInPicture.listScript, [:]) { [weak self, weak wv] value in
            guard let self, let wv, self.liveWebView === wv else { return completion(.failed) }
            if value is String { return completion(PictureInPicture.Outcome(result: value)) }
            guard let pick = PictureInPicture.choose(PictureInPicture.videos(from: value)) else {
                return completion(.noVideo)
            }
            // The request's gesture is also a fresh activation for the page,
            // as a click on its own Picture in Picture button would be: the
            // user asked for this page. Pop-ups stay refused (the pop-up gate
            // wants a real click); full screen shows its notice as always.
            wv.callAsyncJavaScript(PictureInPicture.enterScript, arguments: ["pick": pick], in: nil, in: Tab.agentWorld) { result in
                completion(PictureInPicture.Outcome(result: try? result.get()))
            }
        }
    }
}

extension BrowserWindowController {
    @objc func togglePictureInPicture(_ sender: Any?) {
        guard let tab = current else { return }
        tab.togglePictureInPicture { [weak self] outcome in
            self?.onPictureInPictureForTest?(outcome)
            switch outcome {
            case .entered, .left: break
            case .noVideo, .disabled, .failed: NSSound.beep()
            }
        }
    }

    var canTogglePictureInPicture: Bool {
        Tab.canPictureInPicture && !isReaderShown && current?.liveWebView != nil
    }
}
