import Testing
@testable import CutterCore

@Test func loopEntryResumesInsideJumpsOutside() {
    let seg = Segment(start: 3, end: 6)
    // inside → resume from playhead
    #expect(PlaybackLogic.loopEntry(playhead: 4.5, segment: seg) == 4.5)
    #expect(PlaybackLogic.loopEntry(playhead: 3.0, segment: seg) == 3.0)
    // outside (before/after) → segment start
    #expect(PlaybackLogic.loopEntry(playhead: 1.0, segment: seg) == 3.0)
    #expect(PlaybackLogic.loopEntry(playhead: 9.0, segment: seg) == 3.0)
    // exactly at end counts as outside (end is exclusive)
    #expect(PlaybackLogic.loopEntry(playhead: 6.0, segment: seg) == 3.0)
}

@Test func frameStepMovesOneFrameAndClamps() {
    let fps = 25.0  // 0.04s/frame
    #expect(abs(PlaybackLogic.frameStep(playhead: 1.0, direction: 1, fps: fps, duration: 10) - 1.04) < 1e-9)
    #expect(abs(PlaybackLogic.frameStep(playhead: 1.0, direction: -1, fps: fps, duration: 10) - 0.96) < 1e-9)
    // clamps at bounds
    #expect(PlaybackLogic.frameStep(playhead: 0, direction: -1, fps: fps, duration: 10) == 0)
    #expect(PlaybackLogic.frameStep(playhead: 10, direction: 1, fps: fps, duration: 10) == 10)
    // fps 0 → no move (guards divide-by-zero)
    #expect(PlaybackLogic.frameStep(playhead: 5, direction: 1, fps: 0, duration: 10) == 5)
}
