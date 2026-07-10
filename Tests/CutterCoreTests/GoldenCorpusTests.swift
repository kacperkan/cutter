import Testing
import Foundation
import AVFoundation
@testable import CutterCore

/// T11: codec corpus + the invariants every export must satisfy.
@Suite struct GoldenCorpusTests {
    let probe = FFprobe(ffprobeURL: Fixtures.tools.ffprobe)

    static let corpus: [(name: String, args: [String])] = [
        ("corpus-h264-baseline.mp4", [
            "-f", "lavfi", "-i", "testsrc2=duration=10:size=320x180:rate=24",
            "-f", "lavfi", "-i", "sine=frequency=440:duration=10",
            "-c:v", "libx264", "-profile:v", "baseline", "-g", "48", "-sc_threshold", "0",
            "-pix_fmt", "yuv420p", "-c:a", "aac", "-shortest",
        ]),
        ("corpus-h264-high.mp4", [
            "-f", "lavfi", "-i", "testsrc2=duration=10:size=320x180:rate=24",
            "-f", "lavfi", "-i", "sine=frequency=440:duration=10",
            "-c:v", "libx264", "-profile:v", "high", "-g", "48", "-sc_threshold", "0",
            "-pix_fmt", "yuv420p", "-c:a", "aac", "-shortest",
        ]),
        ("corpus-hevc-sdr.mp4", [
            "-f", "lavfi", "-i", "testsrc2=duration=10:size=320x180:rate=24",
            "-f", "lavfi", "-i", "sine=frequency=440:duration=10",
            "-c:v", "libx265", "-x265-params", "keyint=48:min-keyint=48:scenecut=0",
            "-pix_fmt", "yuv420p", "-tag:v", "hvc1", "-c:a", "aac", "-shortest",
        ]),
        // closed-GOP hevc: the splice path that should survive seam verification
        ("corpus-hevc-closedgop.mp4", [
            "-f", "lavfi", "-i", "testsrc2=duration=10:size=320x180:rate=24",
            "-f", "lavfi", "-i", "sine=frequency=440:duration=10",
            "-c:v", "libx265",
            "-x265-params", "keyint=48:min-keyint=48:scenecut=0:no-open-gop=1",
            "-pix_fmt", "yuv420p", "-tag:v", "hvc1", "-c:a", "aac", "-shortest",
        ]),
    ]

    /// V7: playable in AVFoundation AND decodes clean under ffmpeg.
    /// §B.2: ffmpeg exits 0 despite decode errors — stderr must be checked.
    func assertPlayable(_ url: URL) async throws {
        let asset = AVURLAsset(url: url)
        let playable = try await asset.load(.isPlayable)
        #expect(playable, "\(url.lastPathComponent) not AVFoundation-playable")
        let (_, stderr) = try ProcessRunner().runCapturingStderr(Fixtures.tools.ffmpeg, arguments: [
            "-v", "error", "-i", url.path, "-f", "null", "-",
        ])
        #expect(stderr.isEmpty, "\(url.lastPathComponent) decode errors: \(stderr)")
    }

    @Test(arguments: corpus.map(\.name))
    func smartCutHoldsInvariantsAcrossCorpus(_ name: String) async throws {
        let entry = Self.corpus.first { $0.name == name }!
        let source = Fixtures.generate(name: entry.name, args: entry.args)
        let info = try probe.probe(source)
        let video = try #require(info.videoStreams.first)

        let output = Fixtures.directory.appendingPathComponent("golden-\(name)")
        let cutter = SmartCut(tools: Fixtures.tools)
        let segment = Segment(start: 3.0, end: 6.0)
        let result = try cutter.cut(
            input: source, segment: segment,
            info: info, output: output, scratchDirectory: Fixtures.directory
        )

        let outInfo = try probe.probe(output)
        let outVideo = try #require(outInfo.videoStreams.first)
        let frameDuration = 1.0 / 24.0

        switch result.outcome {
        case .smart:
            // V2/V13: duration −1…+2 frames of the 3s selection
            #expect(outInfo.duration - 3.0 >= -frameDuration - 0.001, "\(name) too short")
            #expect(outInfo.duration - 3.0 <= 2 * frameDuration + 0.001, "\(name) too long")

            // V13: A/V start drift ≤ 1 AAC frame (smart cut only — snap output
            // legitimately carries the source's A/V keyframe misalignment)
            if let audio = outInfo.audioStreams.first {
                let drift = abs((outVideo.startTime ?? 0) - (audio.startTime ?? 0))
                #expect(drift <= 1024.0 / 44100.0 + 0.001, "\(name) A/V drift \(drift)")
            }

            // V11 proxy: no edit list masking the start — video begins at ~0
            #expect((outVideo.startTime ?? 0) < 0.1, "\(name) suspicious start_time")
        case .fellBack(let risk, let snappedStart):
            // V4/V10: fallback is legal (seam verify, risky src) but never silent
            #expect(!risk.reasons.isEmpty)
            // fallback duration = end − snapped keyframe (+ packet granularity)
            let expected = segment.end - snappedStart
            #expect(outInfo.duration >= expected - frameDuration, "\(name) fallback too short")
            #expect(outInfo.duration <= expected + 0.4, "\(name) fallback too long")
        }

        // codec preserved
        #expect(outVideo.codecName == video.codecName)

        // V7 — holds for every outcome, smart or fallback
        try await assertPlayable(output)
    }

    /// Closed-GOP hevc must survive the splice (no fallback) — proves the
    /// seam verifier isn't just failing everything hevc.
    @Test func closedGOPHevcSplices() throws {
        let entry = Self.corpus.first { $0.name == "corpus-hevc-closedgop.mp4" }!
        let source = Fixtures.generate(name: entry.name, args: entry.args)
        let info = try probe.probe(source)
        let output = Fixtures.directory.appendingPathComponent("golden-closedgop-splice.mp4")
        let result = try SmartCut(tools: Fixtures.tools).cut(
            input: source, segment: Segment(start: 3.0, end: 6.0),
            info: info, output: output, scratchDirectory: Fixtures.directory
        )
        #expect(result.outcome == .smart(.splice))
    }

    /// V10/§B.2: h265 output (smart or fallback) carries hvc1 — AVFoundation
    /// refuses hev1-tagged files.
    @Test func hevcOutputTaggedHvc1() throws {
        let entry = Self.corpus.first { $0.name == "corpus-hevc-closedgop.mp4" }!
        let source = Fixtures.generate(name: entry.name, args: entry.args)
        let info = try probe.probe(source)
        let output = Fixtures.directory.appendingPathComponent("golden-hvc1-check.mp4")
        _ = try SmartCut(tools: Fixtures.tools).cut(
            input: source, segment: Segment(start: 3.0, end: 6.0),
            info: info, output: output, scratchDirectory: Fixtures.directory
        )
        let data = try ProcessRunner().run(Fixtures.tools.ffprobe, arguments: [
            "-v", "error", "-select_streams", "v:0",
            "-show_entries", "stream=codec_tag_string", "-print_format", "csv", output.path,
        ])
        let tag = String(data: data, encoding: .utf8) ?? ""
        #expect(tag.contains("hvc1"), "expected hvc1 tag, got: \(tag)")
    }

    /// V7 also holds for keyframe-snap outputs.
    @Test func snapCutOutputPlayable() async throws {
        let output = Fixtures.directory.appendingPathComponent("golden-snap-playable.mp4")
        _ = try SnapCut(tools: Fixtures.tools).cut(
            input: Fixtures.h264TwoSecondGOP, segment: Segment(start: 2.0, end: 6.0),
            mediaDuration: 10, output: output
        )
        try await assertPlayable(output)
    }

    /// V8: CLI and core produce byte-identical output for the same cut + mode.
    @Test func cliAndCoreOutputsIdentical() throws {
        let outDir = Fixtures.directory.appendingPathComponent("golden-v8")
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let process = Process()
        process.executableURL = CLIIntegrationTests.binary
        process.arguments = [
            "cut", Fixtures.h264TwoSecondGOP.path,
            "--seg", "3.0-6.0", "--out-dir", outDir.path,
        ]
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
        let cliOut = outDir.appendingPathComponent("h264-g48-seg01.mp4")

        let coreOut = outDir.appendingPathComponent("core.mp4")
        _ = try SnapCut(tools: Fixtures.tools).cut(
            input: Fixtures.h264TwoSecondGOP, segment: Segment(start: 3.0, end: 6.0),
            mediaDuration: 10, output: coreOut
        )

        let cliData = try Data(contentsOf: cliOut)
        let coreData = try Data(contentsOf: coreOut)
        #expect(cliData == coreData)
    }
}
