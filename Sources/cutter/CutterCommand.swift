import ArgumentParser
import CutterCore
import Foundation

@main
struct CutterCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "cutter",
        abstract: "Lossless video cutter — extract segments from mp4/mov without re-encoding.",
        version: "0.1.0",
        subcommands: [Open.self, Cut.self, Probe.self, Print.self],
        defaultSubcommand: Open.self
    )
}

struct Open: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Launch the Cutter GUI app (optionally opening a video)."
    )

    @Argument(help: "Video file to open (optional).")
    var input: String?

    func run() throws {
        let open = Process()
        open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        open.arguments = ["-a", "Cutter"] + (input.map { [$0] } ?? [])
        try open.run()
        open.waitUntilExit()
        if open.terminationStatus != 0 {
            throw ValidationError(
                "could not launch Cutter — install the app first: ./scripts/package.sh then cp -r dist/Cutter.app /Applications/"
            )
        }
    }
}

struct SegmentOptions: ParsableArguments {
    @Argument(help: "Input video file (mp4/mov).")
    var input: String

    @Option(name: .customLong("seg"), help: "Segment START-END (seconds or HH:MM:SS.mmm). Repeatable.")
    var segments: [String]

    @Flag(help: "Frame-exact smart cut (re-encodes only the boundary GOP).")
    var smart = false

    func parsedSegments() throws -> [Segment] {
        guard !segments.isEmpty else {
            throw ValidationError("at least one --seg required")
        }
        return try segments.map(parseSegment)
    }

    var inputURL: URL { URL(fileURLWithPath: input) }
}

struct Cut: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Cut segments out of a video losslessly."
    )

    @OptionGroup var options: SegmentOptions

    @Option(name: .customLong("out-dir"), help: "Output directory (default: alongside input).")
    var outDir: String?

    func run() throws {
        let tools = try FFmpegLocator.locate()
        let probe = FFprobe(ffprobeURL: tools.ffprobe)
        let info = try probe.probe(options.inputURL)
        let segments = try options.parsedSegments()
        for segment in segments {
            try CutterCore.validate(segment, duration: info.duration)  // V14: before any spawn
        }

        // default (no --out-dir) = <video dir>/<stem>/, created if absent (V23)
        let outputDirectory = outDir.map { URL(fileURLWithPath: $0) }
            ?? defaultOutputDirectory(for: options.inputURL)
        try FileManager.default.createDirectory(
            at: outputDirectory, withIntermediateDirectories: true)

        func warn(_ message: String) {
            FileHandle.standardError.write(Data(("warning: " + message + "\n").utf8))
        }

        for (index, segment) in segments.enumerated() {
            let output = segmentOutputURL(
                input: options.inputURL, index: index, outputDirectory: outputDirectory
            )
            if options.smart {
                let cutter = SmartCut(tools: tools)
                let result = try cutter.cut(
                    input: options.inputURL, segment: segment, info: info, output: output
                )
                // V4: fallback warns on stderr but exits 0 (§I)
                if case .fellBack(let risk, _) = result.outcome {
                    warn(risk.warningText)
                }
            } else {
                let cutter = SnapCut(tools: tools)
                let result = try cutter.cut(
                    input: options.inputURL, segment: segment,
                    mediaDuration: info.duration, output: output
                )
                if abs(result.snappedStart - segment.start) > 1e-6 {
                    warn("segment start \(formatTime(segment.start)) snapped to keyframe \(formatTime(result.snappedStart))")
                }
            }
            print(output.path)
        }
    }
}

struct Probe: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Print stream info (and keyframes in a range) as JSON."
    )

    @Argument(help: "Input video file.")
    var input: String

    @Option(name: .customLong("keyframes"), help: "Also list keyframes in range START-END.")
    var keyframeRange: String?

    struct Output: Encodable {
        struct Video: Encodable {
            let codec: String
            let width: Int
            let height: Int
            let pixFmt: String?
            let bitsPerRawSample: Int?
            let colorTransfer: String?
            let colorPrimaries: String?
            let dolbyVisionProfile: Int?
        }
        struct Audio: Encodable {
            let codec: String
        }
        let duration: Double
        let video: [Video]
        let audio: [Audio]
        let keyframes: [Double]?
    }

    func run() throws {
        let tools = try FFmpegLocator.locate()
        let probe = FFprobe(ffprobeURL: tools.ffprobe)
        let url = URL(fileURLWithPath: input)
        let info = try probe.probe(url)

        var keyframes: [Double]?
        if let range = keyframeRange {
            let segment = try parseSegment(range)
            keyframes = try probe.keyframes(in: url, from: segment.start, to: segment.end)
        }

        let output = Output(
            duration: info.duration,
            video: info.videoStreams.map {
                Output.Video(
                    codec: $0.codecName, width: $0.width, height: $0.height,
                    pixFmt: $0.pixFmt, bitsPerRawSample: $0.bitsPerRawSample,
                    colorTransfer: $0.colorTransfer, colorPrimaries: $0.colorPrimaries,
                    dolbyVisionProfile: $0.dolbyVisionProfile
                )
            },
            audio: info.audioStreams.map { Output.Audio(codec: $0.codecName) },
            keyframes: keyframes
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        print(String(data: try encoder.encode(output), encoding: .utf8)!)
    }
}

struct Print: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Emit the ffmpeg command(s) for a cut without running them."
    )

    @OptionGroup var options: SegmentOptions

    func run() throws {
        let tools = try FFmpegLocator.locate()
        let probe = FFprobe(ffprobeURL: tools.ffprobe)
        let info = try probe.probe(options.inputURL)
        let segments = try options.parsedSegments()
        for segment in segments {
            try CutterCore.validate(segment, duration: info.duration)
        }

        for (index, segment) in segments.enumerated() {
            let output = segmentOutputURL(
                input: options.inputURL, index: index, outputDirectory: nil
            )
            if options.smart {
                guard let video = info.videoStreams.first else {
                    throw ValidationError("no video stream in \(options.input)")
                }
                guard let keyframe = try KeyframeIndex.nextKeyframe(
                    in: options.inputURL, at: segment.start, probe: probe
                ) else {
                    throw ValidationError("no keyframe within \(Int(KeyframeIndex.retryWindow))s of \(formatTime(segment.start))")
                }
                let plan = SmartCutPlan.plan(
                    input: options.inputURL, segment: segment, nextKeyframe: keyframe,
                    video: video, mediaInfo: info, output: output,
                    scratchDirectory: FileManager.default.temporaryDirectory
                )
                print(CommandText.smartScript(plan: plan))
            } else {
                guard let snapped = try KeyframeIndex.previousKeyframe(
                    in: options.inputURL, at: segment.start, probe: probe
                ) else {
                    throw ValidationError("no keyframe within \(Int(KeyframeIndex.retryWindow))s of \(formatTime(segment.start))")
                }
                print(CommandText.snapOneLiner(
                    input: options.inputURL, snappedStart: snapped,
                    end: segment.end, output: output
                ))
            }
        }
    }
}
