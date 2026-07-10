import Foundation

/// ffprobe wrapper: stream/format probing and windowed keyframe reads (§R.5).
public struct FFprobe: Sendable {
    let ffprobeURL: URL
    let runner: any CommandRunning

    public init(ffprobeURL: URL, runner: any CommandRunning = ProcessRunner()) {
        self.ffprobeURL = ffprobeURL
        self.runner = runner
    }

    public func probe(_ file: URL) throws -> MediaInfo {
        let data = try runner.run(ffprobeURL, arguments: [
            "-v", "error",
            "-print_format", "json",
            "-show_format",
            "-show_streams",
            file.path,
        ])
        return try MediaInfo.parse(ffprobeJSON: data)
    }

    /// Keyframe times (seconds) within `interval`, demux-only via -show_packets.
    /// Never scans the whole file — callers pass a window around the point of
    /// interest (10s, retried at 60s), per §R.5.
    public func keyframes(in file: URL, from: Double, to: Double) throws -> [Double] {
        let data = try runner.run(ffprobeURL, arguments: [
            "-v", "error",
            "-select_streams", "v:0",
            "-read_intervals", "\(max(0, from))%\(to)",
            "-show_packets",
            "-show_entries", "packet=pts_time,flags",
            "-print_format", "json",
            file.path,
        ])
        return try Self.parseKeyframes(packetJSON: data)
    }

    struct PacketOutput: Decodable {
        struct Packet: Decodable {
            let ptsTime: String?
            let flags: String?

            enum CodingKeys: String, CodingKey {
                case ptsTime = "pts_time"
                case flags
            }
        }
        let packets: [Packet]?
    }

    static func parseKeyframes(packetJSON data: Data) throws -> [Double] {
        let decoded = try JSONDecoder().decode(PacketOutput.self, from: data)
        return (decoded.packets ?? [])
            .filter { $0.flags?.hasPrefix("K") == true }
            .compactMap { $0.ptsTime.flatMap(Double.init) }
            .sorted()
    }

    /// All video packet pts within a window (presentation order) — feeds the
    /// VFR packet-duration-variance gate (V15, §R.8).
    public func videoPacketTimes(in file: URL, from: Double, to: Double) throws -> [Double] {
        let data = try runner.run(ffprobeURL, arguments: [
            "-v", "error",
            "-select_streams", "v:0",
            "-read_intervals", "\(max(0, from))%\(to)",
            "-show_packets",
            "-show_entries", "packet=pts_time",
            "-print_format", "json",
            file.path,
        ])
        let decoded = try JSONDecoder().decode(PacketOutput.self, from: data)
        return (decoded.packets ?? [])
            .compactMap { $0.ptsTime.flatMap(Double.init) }
            .sorted()
    }
}

/// Keyframe lookup around a time, with the 10s→60s window retry from §R.5.
public struct KeyframeIndex {
    public static let initialWindow = 10.0
    public static let retryWindow = 60.0

    /// First keyframe at or after `time`, or nil if none within `retryWindow`.
    public static func nextKeyframe(
        in file: URL, at time: Double, probe: FFprobe
    ) throws -> Double? {
        for window in [initialWindow, retryWindow] {
            let frames = try probe.keyframes(in: file, from: time - 0.5, to: time + window)
            if let hit = frames.first(where: { $0 >= time - 1e-6 }) {
                return hit
            }
        }
        return nil
    }

    /// Last keyframe at or before `time`, or nil if none within `retryWindow`.
    public static func previousKeyframe(
        in file: URL, at time: Double, probe: FFprobe
    ) throws -> Double? {
        for window in [initialWindow, retryWindow] {
            let frames = try probe.keyframes(in: file, from: max(0, time - window), to: time + 0.5)
            if let hit = frames.last(where: { $0 <= time + 1e-6 }) {
                return hit
            }
        }
        return nil
    }
}
