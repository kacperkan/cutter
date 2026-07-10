import Foundation

/// Pure playback decisions (V21, V22) — testable without AVFoundation.
public enum PlaybackLogic {
    /// Where looped playback of `segment` should start given the playhead.
    /// Inside the segment → resume from the playhead; outside → segment start.
    public static func loopEntry(playhead: Double, segment: Segment) -> Double {
        (playhead >= segment.start && playhead < segment.end) ? playhead : segment.start
    }

    /// Playhead after a frame step. `direction` is −1 (back) or +1 (forward).
    /// Clamped to [0, duration]; step = 1/fps.
    public static func frameStep(
        playhead: Double, direction: Int, fps: Double, duration: Double
    ) -> Double {
        guard fps > 0 else { return playhead }
        let stepped = playhead + Double(direction) / fps
        return min(max(0, stepped), duration)
    }
}
