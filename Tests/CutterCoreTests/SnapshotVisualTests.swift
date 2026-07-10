import Testing
import Foundation
import AppKit
@testable import CutterCore

/// Fully automated visual check: renders the real open→waveform→timeline
/// pipeline to PNG via the app's --snapshot hook and asserts waveform pixels
/// are actually visible. Catches "data fine but nothing drawn" regressions
/// without a GUI session.
@Suite struct SnapshotVisualTests {
    static let appBinary: URL = CLIIntegrationTests.binary
        .deletingLastPathComponent()
        .appendingPathComponent("CutterApp")

    /// PNGs land in <repo>/.build/visual-output/ for human inspection.
    static let outputDirectory: URL = {
        let dir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent(".build/visual-output")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    func renderSnapshot(of video: URL, to output: URL) throws {
        let process = Process()
        process.executableURL = Self.appBinary
        process.arguments = ["--snapshot", video.path, output.path]
        process.standardError = Pipe()
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
    }

    /// Fraction of pixels in the teal/cyan family (waveform color).
    func tealRatio(in file: URL) throws -> Double {
        let data = try Data(contentsOf: file)
        let image = try #require(NSBitmapImageRep(data: data))
        var teal = 0, total = 0
        for y in stride(from: 0, to: image.pixelsHigh, by: 3) {
            for x in stride(from: 0, to: image.pixelsWide, by: 3) {
                guard let color = image.colorAt(x: x, y: y) else { continue }
                total += 1
                // cyan family: blue & green clearly above red
                if color.blueComponent > color.redComponent + 0.15,
                   color.greenComponent > color.redComponent + 0.1 {
                    teal += 1
                }
            }
        }
        return total > 0 ? Double(teal) / Double(total) : 0
    }

    @Test func timelineRendersVisibleWaveform() throws {
        let output = Self.outputDirectory.appendingPathComponent("waveform.png")
        try renderSnapshot(of: Fixtures.h264TwoSecondGOP, to: output)
        let ratio = try tealRatio(in: output)
        print("visual output: \(output.path)")
        #expect(ratio > 0.05, "waveform pixels missing — teal ratio \(ratio)")
    }

    @Test func noAudioFileRendersTimelineWithoutWaveform() throws {
        let silent = Fixtures.generate(name: "no-audio.mp4", args: [
            "-f", "lavfi", "-i", "testsrc2=duration=2:size=320x180:rate=24",
            "-c:v", "libx264", "-pix_fmt", "yuv420p",
        ])
        let output = Self.outputDirectory.appendingPathComponent("silent.png")
        try renderSnapshot(of: silent, to: output)
        let ratio = try tealRatio(in: output)
        print("visual output: \(output.path)")
        #expect(ratio < 0.05, "unexpected waveform on silent file — ratio \(ratio)")
    }
}
