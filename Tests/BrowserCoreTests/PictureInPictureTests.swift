import Foundation
import Testing
@testable import BrowserCore

@Suite struct PictureInPictureTests {
    typealias V = PictureInPicture.Video

    @Test func aPlayingVideoWinsOverABiggerPausedOne() {
        let videos = [
            V(index: 0, isPlaying: false, hasPicture: true, visibleArea: 900 * 500),
            V(index: 1, isPlaying: true, hasPicture: true, visibleArea: 320 * 180),
        ]
        #expect(PictureInPicture.choose(videos) == 1)
    }

    @Test func amongPlayingVideosTheLargestOnScreen() {
        let videos = [
            V(index: 0, isPlaying: true, hasPicture: true, visibleArea: 200 * 100),
            V(index: 1, isPlaying: true, hasPicture: true, visibleArea: 640 * 360),
            V(index: 2, isPlaying: true, hasPicture: true, visibleArea: 0), // scrolled away
        ]
        #expect(PictureInPicture.choose(videos) == 1)
    }

    @Test func aPlayingVideoScrolledOutOfViewStillCounts() {
        // The user scrolled past the player to read the comments: still theirs.
        #expect(PictureInPicture.choose([V(index: 0, isPlaying: true, hasPicture: true, visibleArea: 0)]) == 0)
    }

    @Test func nothingPlayingTakesTheLargestVisible() {
        let videos = [
            V(index: 0, isPlaying: false, hasPicture: true, visibleArea: 480 * 270),
            V(index: 1, isPlaying: false, hasPicture: true, visibleArea: 800 * 450),
        ]
        #expect(PictureInPicture.choose(videos) == 1)
    }

    @Test func tinyOrHiddenPausedVideosAreNeverPicked() {
        // A 1×1 tracking video or a small avatar loop isn't "the video".
        #expect(PictureInPicture.choose([V(index: 0, isPlaying: false, hasPicture: true, visibleArea: 1)]) == nil)
        #expect(PictureInPicture.choose([V(index: 0, isPlaying: false, hasPicture: true, visibleArea: 64 * 64)]) == nil)
        #expect(PictureInPicture.choose([V(index: 0, isPlaying: false, hasPicture: true, visibleArea: 0)]) == nil)
    }

    @Test func theSitesOptOutIsRespected() {
        let videos = [
            V(index: 0, isPlaying: true, hasPicture: true, isDisabled: true, visibleArea: 900 * 500),
            V(index: 1, isPlaying: false, hasPicture: true, visibleArea: 300 * 200),
        ]
        #expect(PictureInPicture.choose(videos) == 1)
        #expect(PictureInPicture.choose([videos[0]]) == nil)
    }

    @Test func aVideoWithoutAPictureYetIsSkipped() {
        #expect(PictureInPicture.choose([V(index: 0, isPlaying: true, hasPicture: false, visibleArea: 640 * 360)]) == nil)
        #expect(PictureInPicture.choose([]) == nil)
    }

    @Test func parsesTheScriptsList() {
        let raw: [Any] = [
            [true, true, false, NSNumber(value: 1000.5)],
            [false, true, true, NSNumber(value: 20000)],
        ]
        let v = PictureInPicture.videos(from: raw)
        #expect(v == [
            V(index: 0, isPlaying: true, hasPicture: true, isDisabled: false, visibleArea: 1000.5),
            V(index: 1, isPlaying: false, hasPicture: true, isDisabled: true, visibleArea: 20000),
        ])
    }

    @Test func malformedEntriesAreSkippedAndKeepTheirIndex() {
        // Index is the video's place in the page, so a skipped entry doesn't shift the next one.
        let raw: [Any] = [
            "video",
            [true, true, false],
            [true, true, false, NSNumber(value: Double.nan)],
            [true, true, false, NSNumber(value: -5)],
        ]
        let v = PictureInPicture.videos(from: raw)
        #expect(v == [V(index: 3, isPlaying: true, hasPicture: true, visibleArea: 0)])
        #expect(PictureInPicture.videos(from: nil).isEmpty)
        #expect(PictureInPicture.videos(from: "entered").isEmpty)
    }

    @Test func outcomes() {
        #expect(PictureInPicture.Outcome(result: "entered") == .entered)
        #expect(PictureInPicture.Outcome(result: "left") == .left)
        #expect(PictureInPicture.Outcome(result: "none") == .noVideo)
        #expect(PictureInPicture.Outcome(result: "disabled") == .disabled)
        #expect(PictureInPicture.Outcome(result: "something else") == .failed)
        #expect(PictureInPicture.Outcome(result: nil) == .failed)
        #expect(PictureInPicture.Outcome(result: NSNumber(value: 1)) == .failed)
    }
}
