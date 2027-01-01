import Foundation

/// View ▸ Picture in Picture: which video on the page goes into the floating
/// window. Pure data, so the choice is unit-tested without WebKit; the page
/// scripts (`listScript`, `enterScript`) report the candidates and ask for
/// the chosen one.
public enum PictureInPicture {
    /// One `<video>` in the page's main frame, as the script sees it.
    public struct Video: Equatable, Sendable {
        public var index: Int
        /// Playing (not paused, not ended).
        public var isPlaying: Bool
        /// Has a picture to show (readyState ≥ HAVE_METADATA and a size).
        public var hasPicture: Bool
        /// The site turned it off (`disablePictureInPicture`).
        public var isDisabled: Bool
        /// Visible area in the viewport, in CSS px².
        public var visibleArea: Double

        public init(index: Int, isPlaying: Bool, hasPicture: Bool, isDisabled: Bool = false, visibleArea: Double) {
            self.index = index; self.isPlaying = isPlaying; self.hasPicture = hasPicture
            self.isDisabled = isDisabled; self.visibleArea = visibleArea
        }
    }

    /// Smaller than this on screen (e.g. a 1×1 tracking video, an avatar
    /// loop) is never picked unless it is playing.
    public static let minimumArea: Double = 100 * 100

    /// The video to put in Picture in Picture, or nil: a playing video first
    /// (largest on screen), else the largest visible one. A video the site
    /// turned it off for, or without a picture yet, is never picked.
    public static func choose(_ videos: [Video]) -> Int? {
        let able = videos.filter { $0.hasPicture && !$0.isDisabled }
        let playing = able.filter(\.isPlaying)
        if let best = playing.max(by: { $0.visibleArea < $1.visibleArea }) { return best.index }
        return able.filter { $0.visibleArea >= minimumArea }
            .max(by: { $0.visibleArea < $1.visibleArea })?.index
    }

    /// What the page script reports back.
    public enum Outcome: String, Sendable {
        case entered, left, noVideo = "none", disabled, failed

        /// Unknown or missing results count as a failure.
        public init(result: Any?) {
            self = (result as? String).flatMap(Outcome.init(rawValue:)) ?? .failed
        }
    }

    /// Parses the script's candidate list (an array of
    /// `[playing, hasPicture, disabled, area]`); anything malformed is skipped.
    public static func videos(from raw: Any?) -> [Video] {
        guard let list = raw as? [Any] else { return [] }
        return list.enumerated().compactMap { i, item in
            guard let a = item as? [Any], a.count == 4,
                  let playing = a[0] as? Bool, let picture = a[1] as? Bool, let disabled = a[2] as? Bool,
                  let area = (a[3] as? NSNumber)?.doubleValue, area.isFinite else { return nil }
            return Video(index: i, isPlaying: playing, hasPicture: picture, isDisabled: disabled, visibleArea: max(0, area))
        }
    }

    /// Both scripts run as async functions in the browser's isolated world
    /// (the page can't see or change them, nor the variable they share).
    /// The list runs without a user gesture: with a video of the page in
    /// Picture in Picture it leaves (no gesture needed), otherwise it keeps
    /// the videos it saw for `enterScript` and returns their list. Returns an
    /// `Outcome` raw value or the list.
    public static let listScript = """
    if (document.pictureInPictureElement) {
      globalThis.zsPipVideos = null;
      try { await document.exitPictureInPicture(); return 'left'; } catch (e) { return 'failed'; }
    }
    const vids = Array.from(document.querySelectorAll('video'));
    globalThis.zsPipVideos = vids;
    const vw = innerWidth, vh = innerHeight;
    return vids.map(v => {
      const r = v.getBoundingClientRect();
      const w = Math.max(0, Math.min(r.right, vw) - Math.max(r.left, 0));
      const h = Math.max(0, Math.min(r.bottom, vh) - Math.max(r.top, 0));
      const playing = !v.paused && !v.ended;
      const picture = v.readyState >= 1 && v.videoWidth > 0 && v.videoHeight > 0;
      return [playing, picture, v.disablePictureInPicture === true, w * h];
    });
    """

    /// Enters with video `pick` of the last list, in the same document: a
    /// new page (the tab navigated meanwhile) has no list, and a video that
    /// left the page or was turned off since is refused. The only call with a
    /// user gesture, which WebKit requires for the request.
    public static let enterScript = """
    const vids = globalThis.zsPipVideos;
    globalThis.zsPipVideos = null;
    const v = vids && vids[pick];
    if (!v || !v.isConnected) return 'none';
    if (v.disablePictureInPicture) return 'disabled';
    try { await v.requestPictureInPicture(); return 'entered'; } catch (e) { return 'failed'; }
    """
}
