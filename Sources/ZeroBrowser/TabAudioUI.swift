import AppKit
import BrowserCore
import WebKit

/// WebKit's page audio calls. Public WebKit has no "is this page making
/// sound" or "mute this page" API; Safari uses these, available since
/// macOS 10.13. Every call checks the selector first, so a WebKit without
/// them shows no speaker and mutes nothing instead of crashing.
enum PageAudio {
    private static let playingKey = "_isPlayingAudio"
    private static let mutedStateSel = NSSelectorFromString("_mediaMutedState")
    private static let setMutedSel = NSSelectorFromString("_setPageMuted:")

    static var isAvailable: Bool {
        WKWebView.instancesRespond(to: NSSelectorFromString(playingKey))
            && WKWebView.instancesRespond(to: mutedStateSel) && WKWebView.instancesRespond(to: setMutedSel)
    }

    static func isPlaying(_ wv: WKWebView) -> Bool {
        guard wv.responds(to: NSSelectorFromString(playingKey)) else { return false }
        return (wv.value(forKey: playingKey) as? Bool) ?? false
    }

    static func mutedState(_ wv: WKWebView) -> UInt? {
        guard wv.responds(to: mutedStateSel) else { return nil }
        return (wv.value(forKey: "_mediaMutedState") as? NSNumber)?.uintValue
    }

    /// Devices WebKit reports paused. A state this code doesn't know counts
    /// as paused: muting must never resume it.
    static func pausedDevices(_ wv: WKWebView) -> Set<MediaDevice> {
        func paused(_ s: WKMediaCaptureState) -> Bool {
            switch s { case .active, .none: return false; case .muted: return true
            @unknown default: return true }
        }
        var set: Set<MediaDevice> = []
        if paused(wv.cameraCaptureState) { set.insert(.camera) }
        if paused(wv.microphoneCaptureState) { set.insert(.microphone) }
        return set
    }

    /// Mutes or unmutes the page's sound, leaving camera, microphone and
    /// screen capture as they are (see `PageMuteBits`). `pausedByUser`:
    /// devices the user paused in this tab, which WebKit may not report yet.
    static func setMuted(_ muted: Bool, in wv: WKWebView, pausedByUser: Set<MediaDevice>) {
        guard let current = mutedState(wv), wv.responds(to: setMutedSel) else { return }
        // The user's pause counts until WebKit reports the device closed.
        let open = Set(MediaDevice.allCases.filter { ($0 == .camera ? wv.cameraCaptureState : wv.microphoneCaptureState) != .none })
        let paused = pausedDevices(wv).union(pausedByUser.intersection(open))
        let new = PageMuteBits.state(current: current, audioMuted: muted, paused: paused)
        guard new != current else { return }
        typealias SetMuted = @convention(c) (AnyObject, Selector, UInt) -> Void
        let imp = unsafeBitCast(wv.method(for: setMutedSel), to: SetMuted.self)
        imp(wv, setMutedSel, new)
        for device in PageMuteBits.devicesToResume(paused: paused, newState: new) {
            switch device {
            case .camera: wv.setCameraCaptureState(.active)
            case .microphone: wv.setMicrophoneCaptureState(.active)
            }
        }
    }
}

/// Key-value observation of `_isPlayingAudio` (a string key: Swift key
/// paths can't name it). Removed when released; holds the web view so the
/// removal always has its object.
final class PageAudioObserver: NSObject {
    private let webView: WKWebView
    private let onChange: () -> Void
    private let active: Bool

    init(_ wv: WKWebView, onChange: @escaping () -> Void) {
        webView = wv
        self.onChange = onChange
        active = wv.responds(to: NSSelectorFromString("_isPlayingAudio"))
        super.init()
        if active { wv.addObserver(self, forKeyPath: "_isPlayingAudio", options: [], context: nil) }
    }

    deinit {
        if active { webView.removeObserver(self, forKeyPath: "_isPlayingAudio") }
    }

    override func observeValue(forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?) {
        let f = onChange
        DispatchQueue.main.async { f() }
    }
}

extension Tab {
    /// Sound state for the strip, the address bar and the menu. A sleeping
    /// tab plays nothing (tabs playing sound are never put to sleep).
    var audio: TabAudio {
        TabAudio(isPlaying: liveWebView.map(PageAudio.isPlaying) ?? false, isMuted: isMuted)
    }

    /// Mutes or unmutes this tab. A sleeping tab gets it when it wakes.
    func setMuted(_ muted: Bool) {
        guard muted != isMuted else { return }
        isMuted = muted
        if let wv = liveWebView { PageAudio.setMuted(muted, in: wv, pausedByUser: capturePausedByUser) }
        onChange?()
    }
}

extension BrowserWindowController {
    /// Adds the speaker to a tab's button, unless the camera/microphone mark
    /// is there (that one matters more); the tooltip says both.
    static func markAudio(_ b: NSButton, audio: TabAudio) {
        guard audio.showsMark, let symbol = audio.symbol else { return }
        if b.image == nil {
            let config = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
                .applying(.init(paletteColors: [.secondaryLabelColor]))
            b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: audio.label)?.withSymbolConfiguration(config)
            b.imagePosition = .imageLeading
        }
        b.toolTip = (b.toolTip.map { $0 + "\n" } ?? "") + audio.label
        let base = b.accessibilityLabel() ?? b.title
        b.setAccessibilityLabel("\(base), \(audio.label)")
    }

    /// The speaker in the address bar for the tab in front: click to mute
    /// or unmute.
    func syncAudioButton() {
        let audio = current?.audio ?? TabAudio()
        audioButton.isHidden = !audio.showsMark
        guard audio.showsMark, let symbol = audio.symbol else { return }
        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        audioButton.image = NSImage(systemSymbolName: symbol, accessibilityDescription: audio.label)?.withSymbolConfiguration(config)
        audioButton.contentTintColor = .secondaryLabelColor
        audioButton.toolTip = audio.isMuted ? "Tab muted. Click to unmute." : "Playing audio. Click to mute."
        audioButton.setAccessibilityLabel(audio.isMuted ? "Unmute tab" : "Mute tab")
    }

    @objc func toggleMuteCurrentTab(_ sender: Any?) {
        guard let tab = current else { return }
        tab.setMuted(!tab.isMuted)
    }

    @objc func tabMenuToggleMute(_ sender: Any?) {
        guard let tab = (sender as? NSMenuItem)?.representedObject as? Tab, tabs.contains(where: { $0 === tab }) else { return }
        tab.setMuted(!tab.isMuted)
    }
}
