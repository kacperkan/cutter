import Testing
import Foundation
@testable import CutterCore

@Suite struct SmartCutIntegrationTests {
    let cutter = SmartCut(tools: Fixtures.tools)
    let probe = FFprobe(ffprobeURL: Fixtures.tools.ffprobe)
    let input = Fixtures.h264TwoSecondGOP

    func info() throws -> MediaInfo { try probe.probe(input) }

    // V2: output starts at the exact selected frame — duration equals the
    // selection (a snap cut of 3.0→6.0 would give ~4s; smart must give ~3s).
    @Test func smartCutIsFrameExact() throws {
        let output = Fixtures.directory.appendingPathComponent("smart-3to6.mp4")
        let result = try cutter.cut(
            input: input, segment: Segment(start: 3.0, end: 6.0),
            info: info(), output: output, scratchDirectory: Fixtures.directory
        )
        #expect(result.outcome == .smart(.splice))

        let outInfo = try probe.probe(output)
        let frameDuration = 1.0 / 24.0
        // V13: duration = expected −1…+2 video frames (§B.1: end packet granularity)
        #expect(outInfo.duration - 3.0 >= -frameDuration - 0.001)
        #expect(outInfo.duration - 3.0 <= 2 * frameDuration + 0.001)

        // V13: |audio_start − video_start| ≤ 1 audio frame (AAC@44.1kHz ≈ 23.2ms)
        let video = try #require(outInfo.videoStreams.first)
        let audio = try #require(outInfo.audioStreams.first)
        let drift = abs((video.startTime ?? 0) - (audio.startTime ?? 0))
        #expect(drift <= 1024.0 / 44100.0 + 0.001)

        // codec preserved through splice (V1-adjacent: no silent transcode drift)
        let srcVideo = try #require(try info().videoStreams.first)
        #expect(video.codecName == srcVideo.codecName)
        #expect(video.pixFmt == srcVideo.pixFmt)
    }

    @Test func exactKeyframeStartUsesPlainCopy() throws {
        let output = Fixtures.directory.appendingPathComponent("smart-2to6.mp4")
        let result = try cutter.cut(
            input: input, segment: Segment(start: 2.0, end: 6.0),
            info: info(), output: output, scratchDirectory: Fixtures.directory
        )
        #expect(result.outcome == .smart(.copyOnly))
        let outInfo = try probe.probe(output)
        #expect(abs(outInfo.duration - 4.0) < 0.25)
    }

    @Test func segmentInsideOneGOPFullyReencodes() throws {
        let output = Fixtures.directory.appendingPathComponent("smart-insidegop.mp4")
        let result = try cutter.cut(
            input: input, segment: Segment(start: 2.5, end: 3.5),
            info: info(), output: output, scratchDirectory: Fixtures.directory
        )
        #expect(result.outcome == .smart(.fullReencode))
        let outInfo = try probe.probe(output)
        #expect(abs(outInfo.duration - 1.0) <= 1.0 / 24.0 + 0.001)
    }

    // V4: risky source → keyframe-snap fallback, cut succeeds, warning carried
    @Test func riskySourceFallsBackToSnap() throws {
        let hdr = Fixtures.generate(name: "hevc-10bit-hdr.mp4", args: [
            "-f", "lavfi", "-i", "testsrc2=duration=3:size=320x180:rate=24",
            "-c:v", "libx265", "-pix_fmt", "yuv420p10le",
            "-x265-params", "colorprim=bt2020:transfer=smpte2084:colormatrix=bt2020nc",
            "-tag:v", "hvc1",
        ])
        let hdrInfo = try probe.probe(hdr)
        let output = Fixtures.directory.appendingPathComponent("smart-hdr-fallback.mp4")
        let result = try cutter.cut(
            input: hdr, segment: Segment(start: 0.5, end: 2.0),
            info: hdrInfo, output: output, scratchDirectory: Fixtures.directory
        )
        guard case .fellBack(let risk, _) = result.outcome else {
            Issue.record("expected fallback, got \(result.outcome)")
            return
        }
        #expect(risk.reasons.contains(.tenBit))
        #expect(FileManager.default.fileExists(atPath: output.path))
        // fallback output is still lossless: same codec, no re-encode
        let outInfo = try probe.probe(output)
        #expect(outInfo.videoStreams.first?.pixFmt == "yuv420p10le")
    }

    // splice intermediates cleaned up on success
    @Test func spliceIntermediatesRemoved() throws {
        let scratch = Fixtures.directory.appendingPathComponent("smart-scratch")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        let output = Fixtures.directory.appendingPathComponent("smart-clean.mp4")
        _ = try cutter.cut(
            input: input, segment: Segment(start: 3.0, end: 6.0),
            info: info(), output: output, scratchDirectory: scratch
        )
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: scratch.path)
        #expect(leftovers.isEmpty)
    }
}

@Suite struct SmartCutCLITests {
    @Test func cutSmartViaCLIWarnsAndSucceedsOnRiskySource() throws {
        let hdr = Fixtures.generate(name: "hevc-10bit-hdr.mp4", args: [
            "-f", "lavfi", "-i", "testsrc2=duration=3:size=320x180:rate=24",
            "-c:v", "libx265", "-pix_fmt", "yuv420p10le",
            "-x265-params", "colorprim=bt2020:transfer=smpte2084:colormatrix=bt2020nc",
            "-tag:v", "hvc1",
        ])
        let outDir = Fixtures.directory.appendingPathComponent("cli-smart-out")
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let process = Process()
        process.executableURL = CLIIntegrationTests.binary
        process.arguments = ["cut", hdr.path, "--seg", "0.5-2.0", "--smart", "--out-dir", outDir.path]
        let err = Pipe()
        process.standardOutput = Pipe()
        process.standardError = err
        try process.run()
        let stderr = err.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        // §I: CLI risky-src fallback = warn stderr, exit 0
        #expect(process.terminationStatus == 0)
        #expect(String(data: stderr, encoding: .utf8)!.contains("frame-exact cut unavailable"))
    }
}
