import Testing
import Foundation
@testable import CutterCore

private func testVideo(codec: String = "h264", level: Int? = 31) -> VideoStreamInfo {
    VideoStreamInfo(
        index: 0, codecName: codec, width: 640, height: 360,
        pixFmt: "yuv420p", bitsPerRawSample: nil,
        colorTransfer: nil, colorPrimaries: nil,
        rFrameRate: Rational("24/1"), avgFrameRate: Rational("24/1"),
        timeBase: Rational("1/12288"), bitRate: 1_000_000, level: level,
        hasBFrames: 2, hasDolbyVision: false, dolbyVisionProfile: nil, startTime: nil
    )
}

private func testMedia() -> MediaInfo {
    MediaInfo(duration: 10, formatBitRate: 1_200_000,
              videoStreams: [testVideo()], audioStreams: [], otherStreamCount: 0)
}

private let input = URL(fileURLWithPath: "/videos/my clip.mp4")
private let output = URL(fileURLWithPath: "/videos/out.mp4")
private let scratch = URL(fileURLWithPath: "/tmp/scratch")

@Test func planCopyOnlyWhenStartIsKeyframe() {
    let plan = SmartCutPlan.plan(
        input: input, segment: Segment(start: 2.0, end: 6.0), nextKeyframe: 2.0,
        video: testVideo(), mediaInfo: testMedia(), output: output, scratchDirectory: scratch
    )
    #expect(plan.strategy == .copyOnly)
    #expect(plan.steps.count == 1)
    #expect(plan.concatListContent == nil)
}

@Test func planFullReencodeWhenSegmentInsideGOP() {
    let plan = SmartCutPlan.plan(
        input: input, segment: Segment(start: 2.5, end: 3.5), nextKeyframe: 4.0,
        video: testVideo(), mediaInfo: testMedia(), output: output, scratchDirectory: scratch
    )
    #expect(plan.strategy == .fullReencode)
    #expect(plan.steps.count == 1)
    #expect(plan.steps[0].arguments.contains("libx264"))
}

@Test func planSpliceStructure() {
    let plan = SmartCutPlan.plan(
        input: input, segment: Segment(start: 2.5, end: 8.0), nextKeyframe: 4.0,
        video: testVideo(), mediaInfo: testMedia(), output: output, scratchDirectory: scratch
    )
    #expect(plan.strategy == .splice)
    #expect(plan.steps.count == 3)

    let encode = plan.steps[0].arguments
    #expect(encode.contains("libx264"))
    #expect(encode.contains("1200000"))  // 1M × 1.2 (§R.2)
    #expect(encode.contains("-level:v") && encode.contains("31"))
    #expect(encode.contains("auto"))  // V9, §B.1

    let copy = plan.steps[1].arguments
    #expect(copy.contains("copy"))
    #expect(copy.contains("auto"))  // V9, §B.1

    let concat = plan.steps[2].arguments
    #expect(concat.contains("+genpts"))     // §R.6
    #expect(concat.contains("+faststart"))  // §R.6
    #expect(concat.contains("-ignore_unknown"))  // V12
    let list = try! #require(plan.concatListContent)
    #expect(list.contains("smartcut-encode") && list.contains("smartcut-copy"))
}

@Test func hevcPlanCarriesHev1Tag() {
    let plan = SmartCutPlan.plan(
        input: input, segment: Segment(start: 2.5, end: 8.0), nextKeyframe: 4.0,
        video: testVideo(codec: "hevc"), mediaInfo: testMedia(),
        output: output, scratchDirectory: scratch
    )
    // V10/§B.2: hev1 on the splice-tolerant encode part, hvc1 on the final
    // output (AVFoundation refuses hev1)
    #expect(plan.steps[0].arguments.contains("hev1"))
    #expect(plan.steps[2].arguments.contains("hvc1"))
    #expect(plan.steps[0].arguments.contains("libx265"))
}

@Test func quotingHandlesSpacesAndQuotes() {
    #expect(CommandText.quote("/plain/path.mp4") == "/plain/path.mp4")
    #expect(CommandText.quote("/with space.mp4") == "'/with space.mp4'")
    #expect(CommandText.quote("it's") == "'it'\\''s'")
}

@Test func oneLinerQuotesPathsAndIsSingleLine() {
    let text = CommandText.snapOneLiner(input: input, snappedStart: 2, end: 6, output: output)
    #expect(!text.contains("\n"))
    #expect(text.hasPrefix("ffmpeg "))
    #expect(text.contains("'/videos/my clip.mp4'"))
}

// V5: the copied one-liner, run through a real shell, reproduces the snap cut.
@Suite struct OneLinerParityTests {
    @Test func copiedCommandReproducesSnapCut() throws {
        let probe = FFprobe(ffprobeURL: Fixtures.tools.ffprobe)
        let source = Fixtures.h264TwoSecondGOP

        let appOut = Fixtures.directory.appendingPathComponent("parity-app.mp4")
        let cutter = SnapCut(tools: Fixtures.tools)
        let result = try cutter.cut(
            input: source, segment: Segment(start: 3.0, end: 6.0),
            mediaDuration: 10, output: appOut
        )

        let shellOut = Fixtures.directory.appendingPathComponent("parity-shell.mp4")
        let command = CommandText.snapOneLiner(
            input: source, snappedStart: result.snappedStart, end: 6.0, output: shellOut
        ).replacingOccurrences(of: "ffmpeg ", with: CommandText.quote(Fixtures.tools.ffmpeg.path) + " ")
        _ = try ProcessRunner().run(
            URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", command]
        )

        let a = try probe.probe(appOut)
        let b = try probe.probe(shellOut)
        #expect(abs(a.duration - b.duration) < 0.01)
        #expect(a.videoStreams.first?.codecName == b.videoStreams.first?.codecName)
        let sizeA = try FileManager.default.attributesOfItem(atPath: appOut.path)[.size] as? Int
        let sizeB = try FileManager.default.attributesOfItem(atPath: shellOut.path)[.size] as? Int
        #expect(sizeA == sizeB)
    }
}
