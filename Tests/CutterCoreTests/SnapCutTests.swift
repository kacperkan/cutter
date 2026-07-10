import Testing
import Foundation
@testable import CutterCore

// MARK: - V14 validation (no ffmpeg spawn on invalid input)

final class SpyRunner: CommandRunning, @unchecked Sendable {
    var calls = 0
    func run(_ tool: URL, arguments: [String]) throws -> Data {
        calls += 1
        return Data()
    }
}

@Test(arguments: [
    Segment(start: -1, end: 5),
    Segment(start: 5, end: 5),
    Segment(start: 6, end: 5),
    Segment(start: 0, end: 11),
])
func invalidSegmentRejectedBeforeSpawn(_ seg: Segment) {
    let spy = SpyRunner()
    let cutter = SnapCut(
        tools: FFmpegTools(ffmpeg: URL(fileURLWithPath: "/x"), ffprobe: URL(fileURLWithPath: "/x")),
        runner: spy
    )
    #expect(throws: SegmentError.self) {
        try cutter.cut(
            input: URL(fileURLWithPath: "/in.mp4"),
            segment: seg, mediaDuration: 10,
            output: URL(fileURLWithPath: "/out.mp4")
        )
    }
    #expect(spy.calls == 0)
}

@Test func timeFormatting() {
    #expect(formatTime(0) == "00:00:00.000")
    #expect(formatTime(83.456) == "00:01:23.456")
    #expect(formatTime(3661.5) == "01:01:01.500")
}

@Test func argumentsUseSSBeforeInputAndPolicy() {
    let args = SnapCut.arguments(
        input: URL(fileURLWithPath: "/in.mp4"), start: 2, end: 6,
        output: URL(fileURLWithPath: "/out.mp4"), policy: .concatSegment
    )
    let ssIndex = try! #require(args.firstIndex(of: "-ss"))
    let inputIndex = try! #require(args.firstIndex(of: "-i"))
    #expect(ssIndex < inputIndex)  // §R.6: -ss before -i
    #expect(args.contains("auto"))  // V9, §B.1
    #expect(args.contains("-ignore_unknown"))  // V12
}

// MARK: - integration: V1 (streams identical) + V3 (starts at keyframe ≤ start)

@Suite struct SnapCutIntegrationTests {
    let cutter = SnapCut(tools: Fixtures.tools)
    let probe = FFprobe(ffprobeURL: Fixtures.tools.ffprobe)
    let input = Fixtures.h264TwoSecondGOP

    @Test func cutSnapsBackToKeyframeAndPreservesStreams() throws {
        let output = Fixtures.directory.appendingPathComponent("snap-3to6.mp4")
        let result = try cutter.cut(
            input: input, segment: Segment(start: 3.0, end: 6.0),
            mediaDuration: 10, output: output
        )

        // V3: snapped to keyframe at/below 3.0 (fixture keyframes at 0,2,4,…)
        #expect(abs(result.snappedStart - 2.0) < 0.1)

        // V1: same codec/pix_fmt, no re-encode
        let inInfo = try probe.probe(input)
        let outInfo = try probe.probe(output)
        let inVideo = try #require(inInfo.videoStreams.first)
        let outVideo = try #require(outInfo.videoStreams.first)
        #expect(outVideo.codecName == inVideo.codecName)
        #expect(outVideo.pixFmt == inVideo.pixFmt)
        #expect(outVideo.width == inVideo.width)
        #expect(outInfo.audioStreams.first?.codecName == inInfo.audioStreams.first?.codecName)

        // duration = end − snappedStart
        #expect(abs(outInfo.duration - (6.0 - result.snappedStart)) < 0.25)

        // output's first video packet (decode order) is a keyframe; its pts may
        // sit slightly after 0 because audio precedes the video keyframe (§R.6)
        let firstKeyframe = try probe.keyframes(in: output, from: 0, to: 1).first
        #expect(firstKeyframe != nil && firstKeyframe! < 0.2)
    }
}
