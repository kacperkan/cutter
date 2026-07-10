import Testing
import Foundation
@testable import CutterCore

/// Runs the built `cutter` binary (V8: CLI drives the same core as the GUI).
@Suite struct CLIIntegrationTests {
    static let binary: URL = {
        // Tests/CutterCoreTests/CLIIntegrationTests.swift → repo root → .build
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent(".build/debug/cutter")
    }()

    func run(_ arguments: [String]) throws -> (status: Int32, stdout: String, stderr: String) {
        let process = Process()
        process.executableURL = Self.binary
        process.arguments = arguments
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        try process.run()
        let stdout = out.fileHandleForReading.readDataToEndOfFile()
        let stderr = err.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (
            process.terminationStatus,
            String(data: stdout, encoding: .utf8) ?? "",
            String(data: stderr, encoding: .utf8) ?? ""
        )
    }

    @Test func probeEmitsStreamJSON() throws {
        let result = try run(["probe", Fixtures.h264TwoSecondGOP.path, "--keyframes", "0-10"])
        #expect(result.status == 0)
        let json = try JSONSerialization.jsonObject(with: Data(result.stdout.utf8)) as? [String: Any]
        let video = (json?["video"] as? [[String: Any]])?.first
        #expect(video?["codec"] as? String == "h264")
        let keyframes = json?["keyframes"] as? [Double]
        #expect((keyframes?.count ?? 0) >= 4)
    }

    @Test func cutProducesSegmentsAndWarnsOnSnap() throws {
        let outDir = Fixtures.directory.appendingPathComponent("cli-out")
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        let result = try run([
            "cut", Fixtures.h264TwoSecondGOP.path,
            "--seg", "3.0-6.0", "--seg", "0-2",
            "--out-dir", outDir.path,
        ])
        #expect(result.status == 0)
        #expect(result.stderr.contains("snapped"))  // 3.0 → keyframe 2.0
        let expected1 = outDir.appendingPathComponent("h264-g48-seg01.mp4")
        let expected2 = outDir.appendingPathComponent("h264-g48-seg02.mp4")
        #expect(FileManager.default.fileExists(atPath: expected1.path))
        #expect(FileManager.default.fileExists(atPath: expected2.path))
        #expect(result.stdout.contains(expected1.path))
    }

    @Test func invalidSegmentFailsBeforeAnyOutput() throws {
        // V14: end beyond duration → nonzero exit, no files written
        let outDir = Fixtures.directory.appendingPathComponent("cli-invalid")
        try? FileManager.default.removeItem(at: outDir)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        let result = try run([
            "cut", Fixtures.h264TwoSecondGOP.path,
            "--seg", "0-2", "--seg", "5-99",
            "--out-dir", outDir.path,
        ])
        #expect(result.status != 0)
        let contents = try FileManager.default.contentsOfDirectory(atPath: outDir.path)
        #expect(contents.isEmpty)  // second seg invalid → nothing spawned at all
    }

    @Test func printEmitsRunnableOneLiner() throws {
        let result = try run(["print", Fixtures.h264TwoSecondGOP.path, "--seg", "3.0-6.0"])
        #expect(result.status == 0)
        #expect(result.stdout.hasPrefix("ffmpeg "))
        #expect(result.stdout.contains("-c copy"))
        #expect(result.stdout.contains("00:00:02"))  // snapped start rendered
    }

    @Test func openSubcommandIsWired() throws {
        // Verify the GUI-launch subcommand parses without spawning the app.
        let help = try run(["open", "--help"])
        #expect(help.status == 0)
        #expect(help.stdout.contains("Launch the Cutter GUI"))
        // `open` is the default: bare `cutter --help` lists it.
        let root = try run(["--help"])
        #expect(root.stdout.contains("open"))
    }

    @Test func printSmartEmitsScript() throws {
        let result = try run(["print", Fixtures.h264TwoSecondGOP.path, "--seg", "3.0-6.0", "--smart"])
        #expect(result.status == 0)
        #expect(result.stdout.contains("libx264"))
        #expect(result.stdout.contains("concat"))
        #expect(result.stdout.components(separatedBy: "ffmpeg").count > 2)  // multi-command
    }
}
