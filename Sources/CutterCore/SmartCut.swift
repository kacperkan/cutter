import Foundation

/// Frame-exact smart cut executor: plans via SmartCutPlan, runs the steps,
/// and falls back to keyframe-snap on risky sources (§C, V4).
public struct SmartCut {
    public enum Outcome: Equatable, Sendable {
        /// Frame-exact cut performed with the given strategy.
        case smart(SmartCutPlan.Strategy)
        /// Risky source — keyframe-snap used instead. Warning must be shown (V4).
        case fellBack(RiskAssessment, snappedStart: Double)
    }

    public struct Result: Equatable, Sendable {
        public let outcome: Outcome
        public let output: URL
    }

    let tools: FFmpegTools
    let runner: any CommandRunning

    public init(tools: FFmpegTools, runner: any CommandRunning = ProcessRunner()) {
        self.tools = tools
        self.runner = runner
    }

    public func cut(
        input: URL,
        segment: Segment,
        info: MediaInfo,
        output: URL,
        scratchDirectory: URL = FileManager.default.temporaryDirectory
    ) throws -> Result {
        try validate(segment, duration: info.duration)  // V14
        guard let video = info.videoStreams.first else {
            throw SmartCutError.noVideoStream
        }

        let probe = FFprobe(ffprobeURL: tools.ffprobe, runner: runner)

        // V4: risky source → refuse smart cut, snap instead, never fail.
        let risk = try RiskDetector.assess(file: input, video: video, probe: probe)
        if risk.isRisky {
            let snap = SnapCut(tools: tools, runner: runner)
            let result = try snap.cut(
                input: input, segment: segment,
                mediaDuration: info.duration, output: output
            )
            return Result(
                outcome: .fellBack(risk, snappedStart: result.snappedStart),
                output: output
            )
        }

        guard let keyframe = try KeyframeIndex.nextKeyframe(
            in: input, at: segment.start, probe: probe
        ) else {
            throw CutError.noKeyframeFound(near: segment.start)
        }

        let plan = SmartCutPlan.plan(
            input: input, segment: segment, nextKeyframe: keyframe,
            video: video, mediaInfo: info, output: output,
            scratchDirectory: scratchDirectory
        )

        if plan.strategy == .splice, let listContent = plan.concatListContent {
            let listFile = plan.steps[2].arguments.listFileArgument
            try listContent.write(
                to: URL(fileURLWithPath: listFile), atomically: true, encoding: .utf8
            )
        }

        for step in plan.steps {
            _ = try runner.run(tools.ffmpeg, arguments: step.arguments)
        }

        if plan.strategy == .splice {
            for step in plan.steps.dropLast() {
                try? FileManager.default.removeItem(at: step.output)
            }
            let listFile = plan.steps[2].arguments.listFileArgument
            try? FileManager.default.removeItem(at: URL(fileURLWithPath: listFile))

            // V10/§B.2: ffmpeg exits 0 while printing RPS errors at a bad
            // splice (open-GOP CRA). Decode-verify a window around the seam;
            // on errors, fall back to keyframe-snap — never ship a broken file.
            if let seam = plan.spliceOffset,
               try !seamDecodesClean(output: output, seam: seam) {
                try? FileManager.default.removeItem(at: output)
                let snap = SnapCut(tools: tools, runner: runner)
                let result = try snap.cut(
                    input: input, segment: segment,
                    mediaDuration: info.duration, output: output
                )
                return Result(
                    outcome: .fellBack(
                        RiskAssessment(reasons: [.spliceSeamUndecodable]),
                        snappedStart: result.snappedStart
                    ),
                    output: output
                )
            }
        }

        return Result(outcome: .smart(plan.strategy), output: output)
    }

    func seamDecodesClean(output: URL, seam: Double) throws -> Bool {
        let (_, stderr) = try runner.runCapturingStderr(tools.ffmpeg, arguments: [
            "-v", "error",
            "-ss", formatTime(max(0, seam - 1)),
            "-i", output.path,
            "-t", "2",
            "-f", "null", "-",
        ])
        return stderr.isEmpty
    }
}

public enum SmartCutError: Error, LocalizedError, Equatable {
    case noVideoStream

    public var errorDescription: String? {
        switch self {
        case .noVideoStream: return "input has no video stream"
        }
    }
}

private extension [String] {
    /// The value following "-i" — the concat list file path in a concat step.
    var listFileArgument: String {
        guard let index = firstIndex(of: "-i"), index + 1 < count else { return "" }
        return self[index + 1]
    }
}
