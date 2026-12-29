import Foundation
import Testing
@testable import BrowserCore

@Suite struct TabAudioTests {
    @Test func otherTabsToMuteAndUnmute() {
        let quiet = TabAudio(), playing = TabAudio(isPlaying: true), muted = TabAudio(isPlaying: true, isMuted: true)
        let mutedQuiet = TabAudio(isMuted: true)
        let tabs = [playing, quiet, muted, playing, mutedQuiet]
        #expect(TabAudio.othersToMute(tabs, keeping: 0) == [3], "only what can be heard; the kept tab stays")
        #expect(TabAudio.othersToMute(tabs, keeping: nil) == [0, 3])
        #expect(TabAudio.othersToMute(tabs, keeping: 1) == [0, 3])
        #expect(TabAudio.othersToUnmute(tabs, keeping: 2) == [4], "muted tabs except the kept one")
        #expect(TabAudio.othersToUnmute(tabs, keeping: nil) == [2, 4])
        #expect(TabAudio.othersToMute([], keeping: 0).isEmpty && TabAudio.othersToUnmute([quiet], keeping: 0).isEmpty)
        #expect(!muted.isAudible && playing.isAudible && !quiet.isAudible, "WebKit reports a muted page playing: not audible")
    }

    @Test func addressBarSpeakerForTheTabOrTheOthers() {
        let playing = TabAudio(isPlaying: true), muted = TabAudio(isMuted: true)
        #expect(AddressBarAudio.state(front: TabAudio(), othersAudible: false) == .hidden)
        #expect(!AddressBarAudio.hidden.isShown && AddressBarAudio.hidden.symbol == nil && AddressBarAudio.hidden.toolTip == nil)
        #expect(AddressBarAudio.state(front: playing, othersAudible: true) == .tab(playing), "the front tab's own sound first")
        #expect(AddressBarAudio.state(front: muted, othersAudible: true) == .tab(muted))
        let others = AddressBarAudio.state(front: TabAudio(), othersAudible: true)
        #expect(others == .others && others.isShown && others.symbol == "speaker.wave.2")
        #expect(others.toolTip == "Other tabs are playing audio. Click to mute them." && others.accessibilityLabel == "Mute other tabs")
        #expect(AddressBarAudio.tab(playing).toolTip == "Playing audio. Click to mute; ⌥-click to mute other tabs.")
        #expect(AddressBarAudio.tab(muted).toolTip == "Tab muted. Click to unmute." && AddressBarAudio.tab(muted).accessibilityLabel == "Unmute tab")
    }

    @Test func markLabelAndMenu() {
        let quiet = TabAudio()
        #expect(!quiet.showsMark)
        #expect(quiet.symbol == nil)
        #expect(quiet.label == "")
        #expect(quiet.menuTitle == "Mute Tab")

        let playing = TabAudio(isPlaying: true)
        #expect(playing.showsMark)
        #expect(playing.symbol == "speaker.wave.2.fill")
        #expect(playing.label == "Playing audio")
        #expect(playing.menuTitle == "Mute Tab")

        // Muted wins, whether or not WebKit still reports sound.
        for isPlaying in [true, false] {
            let muted = TabAudio(isPlaying: isPlaying, isMuted: true)
            #expect(muted.showsMark, "a muted tab always shows it is muted")
            #expect(muted.symbol == "speaker.slash.fill")
            #expect(muted.label == "Tab muted")
            #expect(muted.menuTitle == "Unmute Tab")
        }
    }

    @Test func muteOnlyTouchesTheAudioBit() {
        let a = PageMuteBits.audio, cap = PageMuteBits.captureDevices, scr = PageMuteBits.screenCapture
        #expect(PageMuteBits.state(current: 0, audioMuted: true, paused: []) == a)
        #expect(PageMuteBits.state(current: a, audioMuted: false, paused: []) == 0)
        // Screen capture paused, and bits we don't know, stay as they are.
        #expect(PageMuteBits.state(current: scr | 1 << 9, audioMuted: true, paused: []) == a | scr | 1 << 9)
        #expect(PageMuteBits.state(current: a | scr | cap, audioMuted: false, paused: [.camera, .microphone]) == scr | cap)
    }

    /// Muting or unmuting a tab must never resume a paused camera or
    /// microphone, even when WebKit doesn't report a single paused device.
    @Test func aPausedDeviceStaysPaused() {
        let cases: [Set<MediaDevice>] = [[.camera], [.microphone], [.camera, .microphone]]
        for paused in cases {
            for muted in [true, false] {
                // WebKit's report (current) has no capture bit for one paused device.
                let s = PageMuteBits.state(current: muted ? 0 : PageMuteBits.audio, audioMuted: muted, paused: paused)
                #expect(s & PageMuteBits.captureDevices != 0, "paused \(paused), muted \(muted)")
                #expect((s & PageMuteBits.audio != 0) == muted)
                #expect(Set(PageMuteBits.devicesToResume(paused: paused, newState: s)).isDisjoint(with: paused),
                        "a paused device is never resumed")
            }
        }
        // Nothing paused: the capture bit isn't set, so a later
        // getUserMedia doesn't start out muted.
        #expect(PageMuteBits.state(current: 0, audioMuted: true, paused: []) & PageMuteBits.captureDevices == 0)
    }

    @Test func theOtherDeviceIsUnpaused() {
        let cap = PageMuteBits.captureDevices
        // Mic paused: the capture bit pauses both, the camera comes back
        // (live or not in use: a later getUserMedia must not start silenced).
        #expect(PageMuteBits.devicesToResume(paused: [.microphone], newState: cap | 1) == [.camera])
        #expect(PageMuteBits.devicesToResume(paused: [.camera], newState: cap) == [.microphone])
        #expect(PageMuteBits.devicesToResume(paused: [.camera, .microphone], newState: cap) == [])
        // Capture bit not set: nothing to undo.
        #expect(PageMuteBits.devicesToResume(paused: [], newState: 1) == [])
    }
}
