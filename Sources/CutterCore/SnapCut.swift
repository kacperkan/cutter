import Foundation

/// Where a cut segment is headed — decides `-avoid_negative_ts` (V9, §B.1).
/// `auto` for concat parts: `make_non_negative` shifts every stream by the
/// global B-frame lead, and the concat demuxer accumulates that shift into
/// extra duration (measured +0.15s on ffmpeg 8.1).
public enum TimestampPolicy: String, Sendable {
    case standalone = "make_zero"
    case concatSegment = "auto"
}

public enum SegmentError: Error, LocalizedError, Equatable {
    case invalid(Segment, duration: Double)

    public var errorDescription: String? {
        switch self {
        case .invalid(let seg, let duration):
            return "invalid segment [\(seg.start), \(seg.end)): need 0 ≤ start < end ≤ \(duration)"
        }
    }
}

/// V14: reject bad segments before any ffmpeg process is spawned.
public func validate(_ segment: Segment, duration: Double) throws {
    guard segment.start >= 0, segment.start < segment.end, segment.end <= duration else {
        throw SegmentError.invalid(segment, duration: duration)
    }
}

/// Lossless keyframe-snap cut: `-ss` before `-i` + `-c copy` (§R.6, V3).
public struct SnapCut {
    public struct Result: Equatable, Sendable {
        /// Keyframe the cut actually starts at (≤ requested start, V3).
        public let snappedStart: Double
        public let output: URL
    }

    let tools: FFmpegTools
    let runner: any CommandRunning

    public init(tools: FFmpegTools, runner: any CommandRunning = ProcessRunner()) {
        self.tools = tools
        self.runner = runner
    }

    /// Pure argument builder — shared by the executor and the command
    /// generator (V5), so the copied command is exactly what the app runs.
    public static func arguments(
        input: URL, start: Double, end: Double, output: URL, policy: TimestampPolicy
    ) -> [String] {
        [
            "-y",
            "-ss", formatTime(start),
            "-i", input.path,
            "-t", formatTime(end - start),
            "-map", "0",
            "-c", "copy",
            "-ignore_unknown",
            "-avoid_negative_ts", policy.rawValue,
            output.path,
        ]
    }

    /// Cuts [segment.start, segment.end) snapped back to the previous keyframe.
    public func cut(
        input: URL, segment: Segment, mediaDuration: Double,
        output: URL, policy: TimestampPolicy = .standalone
    ) throws -> Result {
        try validate(segment, duration: mediaDuration)
        let probe = FFprobe(ffprobeURL: tools.ffprobe, runner: runner)
        guard let snapped = try KeyframeIndex.previousKeyframe(
            in: input, at: segment.start, probe: probe
        ) else {
            throw CutError.noKeyframeFound(near: segment.start)
        }
        let args = Self.arguments(
            input: input, start: snapped, end: segment.end, output: output, policy: policy
        )
        _ = try runner.run(tools.ffmpeg, arguments: args)
        return Result(snappedStart: snapped, output: output)
    }
}

public enum CutError: Error, LocalizedError, Equatable {
    case noKeyframeFound(near: Double)

    public var errorDescription: String? {
        switch self {
        case .noKeyframeFound(let time):
            return "no keyframe found within \(Int(KeyframeIndex.retryWindow))s of \(time)s"
        }
    }
}

/// "HH:MM:SS.mmm" for ffmpeg args and copyable commands.
public func formatTime(_ seconds: Double) -> String {
    let total = max(0, seconds)
    let hours = Int(total) / 3600
    let minutes = (Int(total) % 3600) / 60
    let secs = total - Double(hours * 3600 + minutes * 60)
    return String(format: "%02d:%02d:%06.3f", hours, minutes, secs)
}
