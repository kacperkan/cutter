import Foundation
@testable import CutterCore

/// Generates and caches test videos with the machine's real ffmpeg.
enum Fixtures {
    static let tools = try! FFmpegLocator.locate()

    static let directory: URL = {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("cutter-fixtures")
        try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    /// 10s h264 testsrc2 @24fps with a keyframe every 2s (g=48), AAC tone.
    static let h264TwoSecondGOP: URL = generate(name: "h264-g48.mp4", args: [
        "-f", "lavfi", "-i", "testsrc2=duration=10:size=640x360:rate=24",
        "-f", "lavfi", "-i", "sine=frequency=440:duration=10",
        "-c:v", "libx264", "-g", "48", "-keyint_min", "48", "-sc_threshold", "0",
        "-pix_fmt", "yuv420p",
        "-c:a", "aac",
        "-shortest",
    ])

    private static let lock = NSLock()

    static func generate(name: String, args: [String]) -> URL {
        lock.lock()
        defer { lock.unlock() }
        let out = directory.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: out.path) { return out }
        // write to a temp name first so parallel readers never see a half-written file
        let tmp = directory.appendingPathComponent("tmp-\(name)")
        _ = try! ProcessRunner().run(tools.ffmpeg, arguments: ["-y"] + args + [tmp.path])
        try! FileManager.default.moveItem(at: tmp, to: out)
        return out
    }
}
