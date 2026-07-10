import Foundation

/// Pure planning for a frame-exact smart cut (§R.2–R.4, §R.6). No I/O — the
/// executor (T8) runs these argument lists and the command generator renders
/// them as a copyable script, so both are the same plan by construction (V6).
public struct SmartCutPlan: Equatable, Sendable {
    public enum Strategy: Equatable, Sendable {
        /// Selection starts exactly on a keyframe — plain lossless copy (§R.3).
        case copyOnly
        /// Whole segment sits inside one GOP — re-encode it all (§R.3).
        case fullReencode
        /// Re-encode [start, splice), stream-copy [splice, end), concat.
        case splice
    }

    public struct Step: Equatable, Sendable {
        public let arguments: [String]
        public let output: URL
    }

    public let strategy: Strategy
    public let steps: [Step]
    /// concat list file content for `.splice`, nil otherwise.
    public let concatListContent: String?
    public let finalOutput: URL
    /// Splice time relative to the output start — where seam verification looks.
    public var spliceOffset: Double?

    static let keyframeTolerance = 1e-6

    /// - Parameters:
    ///   - nextKeyframe: first keyframe ≥ segment.start (from KeyframeIndex)
    ///   - video: probed source video stream (codec, bitrate, timebase, level)
    ///   - mediaInfo: for bitrate fallback (§R.2)
    ///   - scratchDirectory: where intermediate splice parts go
    public static func plan(
        input: URL,
        segment: Segment,
        nextKeyframe: Double,
        video: VideoStreamInfo,
        mediaInfo: MediaInfo,
        output: URL,
        scratchDirectory: URL
    ) -> SmartCutPlan {
        let fps = video.avgFrameRate?.doubleValue ?? video.rFrameRate?.doubleValue ?? 30
        let frameDuration = 1.0 / fps

        // §R.3: keyframe at the exact start → no smart cut needed.
        if abs(nextKeyframe - segment.start) < keyframeTolerance {
            let args = SnapCut.arguments(
                input: input, start: segment.start, end: segment.end,
                output: output, policy: .standalone
            )
            return SmartCutPlan(
                strategy: .copyOnly,
                steps: [Step(arguments: args, output: output)],
                concatListContent: nil,
                finalOutput: output,
                spliceOffset: nil
            )
        }

        let encoderArgs = encodeArguments(video: video, mediaInfo: mediaInfo)

        // §R.3: segment entirely between two keyframes → re-encode whole segment.
        if nextKeyframe >= segment.end {
            let args = [
                "-y",
                "-ss", formatTime(segment.start),
                "-i", input.path,
                "-ss", "0",
                "-t", formatTime(segment.duration),
                "-map", "0",
            ] + encoderArgs + [
                "-ignore_unknown",
                "-avoid_negative_ts", TimestampPolicy.standalone.rawValue,
                output.path,
            ]
            return SmartCutPlan(
                strategy: .fullReencode,
                steps: [Step(arguments: args, output: output)],
                concatListContent: nil,
                finalOutput: output,
                spliceOffset: nil
            )
        }

        // Splice: encode head [start, spliceEnd), copy tail [keyframe, end), concat.
        // §R.3 seam arithmetic: one frameDuration subtracted at the boundary.
        let spliceEnd = max(segment.start + frameDuration, nextKeyframe - frameDuration)
        let stem = output.deletingPathExtension().lastPathComponent
        let encodePart = scratchDirectory.appendingPathComponent("\(stem)-smartcut-encode.mp4")
        let copyPart = scratchDirectory.appendingPathComponent("\(stem)-smartcut-copy.mp4")
        let listFile = scratchDirectory.appendingPathComponent("\(stem)-smartcut-concat.txt")

        let encodeStep = Step(
            arguments: [
                "-y",
                "-ss", formatTime(segment.start),
                "-i", input.path,
                "-ss", "0",  // §R.2: without this, output starts with black after merge
                "-t", formatTime(spliceEnd - segment.start),
                "-map", "0",
            ] + encoderArgs + [
                "-ignore_unknown",
                "-avoid_negative_ts", TimestampPolicy.concatSegment.rawValue,
                encodePart.path,
            ],
            output: encodePart
        )

        let copyStep = Step(
            arguments: SnapCut.arguments(
                input: input, start: nextKeyframe, end: segment.end,
                output: copyPart, policy: .concatSegment
            ),
            output: copyPart
        )

        var concatArguments = [
            "-y",
            "-fflags", "+genpts",  // §R.6: fix non-monotonic DTS at the seam
            "-f", "concat", "-safe", "0",
            "-i", listFile.path,
            "-map", "0",
            "-c", "copy",
            "-ignore_unknown",
        ]
        if let timescale = video.timeBase?.denominator {
            concatArguments += ["-video_track_timescale", String(timescale)]
        }
        if video.codecName == "hevc" {
            concatArguments += ["-tag:v", "hvc1"]  // V10, §B.2: AVFoundation refuses hev1
        }
        concatArguments += ["-movflags", "+faststart", output.path]

        let concatStep = Step(arguments: concatArguments, output: output)

        return SmartCutPlan(
            strategy: .splice,
            steps: [encodeStep, copyStep, concatStep],
            concatListContent: "file '\(encodePart.path)'\nfile '\(copyPart.path)'\n",
            finalOutput: output,
            spliceOffset: nextKeyframe - segment.start
        )
    }

    /// §R.2: match codec + bitrate ×1.2 + timebase + B-frames; explicit level;
    /// hev1 tag for h265 (§R.4). Audio and other streams are stream-copied.
    static func encodeArguments(video: VideoStreamInfo, mediaInfo: MediaInfo) -> [String] {
        let encoder: String
        switch video.codecName {
        case "h264": encoder = "libx264"
        case "hevc": encoder = "libx265"
        default: encoder = video.codecName
        }

        let sourceBitRate = video.bitRate ?? mediaInfo.formatBitRate ?? 5_000_000
        let bitrate = Int(Double(sourceBitRate) * 1.2)

        var args = [
            "-c:v", encoder,
            "-b:v", String(bitrate),
            "-c:a", "copy",
        ]
        if let timescale = video.timeBase?.denominator {
            args += ["-video_track_timescale", String(timescale)]
        }
        if video.hasBFrames > 0 {
            args += ["-bf", String(video.hasBFrames)]
        }
        if let level = video.level, level > 0 {
            args += ["-level:v", String(level)]  // §R.2: explicit, unlike LosslessCut
        }
        if video.codecName == "hevc" {
            args += ["-tag:v", "hev1"]
        }
        return args
    }
}
