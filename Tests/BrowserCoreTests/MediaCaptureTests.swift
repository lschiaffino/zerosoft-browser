import Foundation
import Testing
@testable import BrowserCore

@Suite struct MediaCaptureTests {
    @Test func idleShowsNothing() {
        let s = MediaCaptureStatus.idle
        #expect(!s.isCapturing)
        #expect(!s.isLive)
        #expect(s.symbol == nil)
        #expect(s.label == "")
        #expect(s.menu(site: "meet.test").isEmpty)
    }

    @Test func symbolShowsWhatReachesTheSite() {
        #expect(MediaCaptureStatus(camera: .active, microphone: .active).symbol == "video.fill")
        #expect(MediaCaptureStatus(microphone: .active).symbol == "mic.fill")
        // Camera paused, microphone live: the site hears you; say so.
        #expect(MediaCaptureStatus(camera: .paused, microphone: .active).symbol == "mic.fill")
        #expect(MediaCaptureStatus(camera: .paused, microphone: .active).isLive)
        #expect(MediaCaptureStatus(camera: .paused, microphone: .paused).symbol == "video.slash.fill")
        #expect(!MediaCaptureStatus(camera: .paused, microphone: .paused).isLive)
        #expect(MediaCaptureStatus(camera: .paused, microphone: .paused).isCapturing)
        #expect(MediaCaptureStatus(microphone: .paused).symbol == "mic.slash.fill")
    }

    @Test func labels() {
        #expect(MediaCaptureStatus(camera: .active, microphone: .active).label == "Using your camera and microphone")
        #expect(MediaCaptureStatus(camera: .active).label == "Using your camera")
        #expect(MediaCaptureStatus(camera: .paused, microphone: .active).label == "Using your microphone; camera paused")
        #expect(MediaCaptureStatus(camera: .paused, microphone: .paused).label == "Camera and microphone paused")
        #expect(MediaCaptureStatus(microphone: .paused).label == "Microphone paused")
    }

    @Test func menuPausesEachDeviceOnItsOwn() {
        let s = MediaCaptureStatus(camera: .active, microphone: .paused)
        let items = s.menu(site: "meet.test")
        #expect(items.map(\.title) == ["Pause Camera", "Resume Microphone", "",
                                       "Stop Using Camera and Microphone",
                                       "Stop and Don\u{2019}t Allow on \u{201C}meet.test\u{201D}"])
        #expect(items.map(\.action) == [.pause(.camera), .resume(.microphone), nil, .stop, .stopAndRevoke])
        // No site (should not happen on a capturing page): no revoke item.
        #expect(!MediaCaptureStatus(microphone: .active).menu(site: "").contains { $0.action == .stopAndRevoke })
        #expect(MediaCaptureStatus(microphone: .active).menu(site: "x.test").map(\.title).contains("Stop Using Microphone"))
    }

    @Test func targets() {
        let s = MediaCaptureStatus(camera: .active, microphone: .active)
        #expect(s.target(of: .pause(.camera)) == (.paused, nil))
        #expect(s.target(of: .pause(.microphone)) == (nil, .paused))
        #expect(MediaCaptureStatus(camera: .paused).target(of: .resume(.camera)) == (.active, nil))
        // Resume never opens a device the page didn't open.
        #expect(MediaCaptureStatus(camera: .active).target(of: .resume(.microphone)) == (nil, nil))
        #expect(s.target(of: .stop) == (CaptureState.none, CaptureState.none))
        #expect(MediaCaptureStatus(microphone: .paused).target(of: .stopAndRevoke) == (nil, CaptureState.none))
    }

    @Test func revokeForgetsOnlyThatSite() {
        var c = MediaConsent()
        c.allow(frame: "meet.test", top: "meet.test", kind: .cameraAndMicrophone)
        c.allow(frame: "widget.test", top: "meet.test", kind: .camera)
        c.allow(frame: "meet.test", top: "evil-meet.test", kind: .camera)
        c.allow(frame: "x.test", top: "a.meet.test", kind: .microphone)
        #expect(c.allowedDevices(onTop: "meet.test") == [.camera, .microphone])
        c.revoke(onTop: "meet.test")
        #expect(c.allowedDevices(onTop: "meet.test").isEmpty)
        #expect(!c.isAllowed(frame: "widget.test", top: "meet.test", kind: .camera))
        #expect(c.isAllowed(frame: "meet.test", top: "evil-meet.test", kind: .camera))
        #expect(c.isAllowed(frame: "x.test", top: "a.meet.test", kind: .microphone))
    }
}
