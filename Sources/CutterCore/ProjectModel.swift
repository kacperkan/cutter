import Foundation
import Observation
import CutterCore

/// A segment plus its UI affordances (snap preview, copyable commands).
/// `oneLiner` is precomputed off-main (V16): view bodies must never block
/// on a subprocess — that spins the run loop mid-layout and aborts (§B.4).
public struct UISegment: Identifiable, Sendable {
    public let id = UUID()
    public var segment: Segment
    public var snappedStart: Double?
    public var oneLiner: String?

    public init(segment: Segment) {
        self.segment = segment
    }
}

@Observable
@MainActor
public final class ProjectModel {
    public init() {}

    public var fileURL: URL?
    public var info: MediaInfo?
    public var segments: [UISegment] = []
    public var selectedSegmentID: UUID?
    public var keyframes: [Double] = []
    public var waveform = WaveformData(channels: [])
    /// Human-readable waveform pipeline state, shown in the timeline corner.
    public var waveformStatus = ""
    public var smartCutEnabled = true  // §C: GUI export default smart ON
    public var warnings: [String] = []
    public var errorMessage: String?
    public var exporting = false
    public var exportedFiles: [URL] = []
    /// Nil = use the default `<video dir>/<stem>/`; set by "Choose…" (V23).
    public var outputDirectoryOverride: URL?

    private var tools: FFmpegTools?

    public var duration: Double { info?.duration ?? 0 }

    /// Where segments will be written (default folder or the chosen override).
    public var outputDirectory: URL? {
        outputDirectoryOverride ?? fileURL.map(defaultOutputDirectory(for:))
    }

    /// Probes off-main (V16); `onReady(true)` fires on main when loaded.
    public func open(_ url: URL, onReady: @escaping @MainActor (Bool) -> Void = { _ in }) {
        errorMessage = nil
        warnings = []
        segments = []
        keyframes = []
        waveform = WaveformData(channels: [])
        exportedFiles = []
        outputDirectoryOverride = nil  // new video → back to its default folder
        Task.detached {
            do {
                let tools = try FFmpegLocator.locate()
                let probe = FFprobe(ffprobeURL: tools.ffprobe)
                let info = try probe.probe(url)
                await MainActor.run {
                    guard !info.videoStreams.isEmpty else {
                        self.errorMessage = "no video stream in \(url.lastPathComponent)"
                        onReady(false)
                        return
                    }
                    self.tools = tools
                    self.info = info
                    self.fileURL = url
                    self.loadKeyframes(around: 0)
                    self.loadWaveform()
                    onReady(true)
                }
            } catch {
                await MainActor.run {
                    self.errorMessage = error.localizedDescription
                    onReady(false)
                }
            }
        }
    }

    /// §C: windowed keyframe fetch (60s around a point), never a full scan.
    public func loadKeyframes(around time: Double) {
        guard let fileURL, let tools else { return }
        let probe = FFprobe(ffprobeURL: tools.ffprobe)
        let from = max(0, time - KeyframeIndex.retryWindow / 2)
        let to = min(duration, time + KeyframeIndex.retryWindow)
        Task.detached { [keyframes] in
            let fresh = (try? probe.keyframes(in: fileURL, from: from, to: to)) ?? []
            let merged = Array(Set(keyframes + fresh)).sorted()
            await MainActor.run { self.keyframes = merged }
        }
    }

    /// Audio waveform for the timeline background, decoded off-main (V16).
    private func loadWaveform() {
        guard let fileURL, let tools else {
            waveformStatus = "waveform: not initialized"
            return
        }
        guard let audio = info?.audioStreams.first else {
            waveformStatus = "no audio stream"
            return
        }
        waveformStatus = "waveform: extracting…"
        let channelCount = audio.channels
        Task.detached {
            let extractor = WaveformExtractor(tools: tools)
            do {
                // normalize for display — quiet audio otherwise renders as
                // a near-invisible sliver at the midline
                // dense buckets (§C): extracted once, renderer downsamples
                let data = try extractor
                    .waveform(in: fileURL, buckets: 20_000, channelCount: channelCount)
                    .displayNormalized()
                await MainActor.run {
                    self.waveform = data
                    self.waveformStatus = data.isEmpty ? "waveform: empty result" : ""
                }
            } catch {
                await MainActor.run {
                    self.waveformStatus = "waveform failed: \(error.localizedDescription)"
                }
            }
        }
    }

    public func addSegment(start: Double, end: Double) {
        guard duration > 0 else { return }
        let segment = Segment(
            start: max(0, min(start, end)),
            end: min(duration, max(start, end))
        )
        guard segment.duration > 0.01 else { return }
        var ui = UISegment(segment: segment)
        ui.snappedStart = keyframes.last(where: { $0 <= segment.start + 1e-6 })
        segments.append(ui)
        refreshOneLiner(id: ui.id)
        loadKeyframes(around: segment.start)
    }

    public func removeSegment(_ id: UUID) {
        segments.removeAll { $0.id == id }
        if selectedSegmentID == id { selectedSegmentID = nil }
    }

    /// Minimum distance between a segment's borders (V18).
    public static let minSegmentDuration = 0.05

    /// Live border move (V18): clamp to [0, duration] and to
    /// minSegmentDuration from the opposite border — never flips.
    public func updateSegment(id: UUID, start: Double? = nil, end: Double? = nil) {
        guard let index = segments.firstIndex(where: { $0.id == id }) else { return }
        var segment = segments[index].segment
        if let start {
            segment = Segment(
                start: min(max(0, start), segment.end - Self.minSegmentDuration),
                end: segment.end
            )
        }
        if let end {
            segment = Segment(
                start: segment.start,
                end: max(min(duration, end), segment.start + Self.minSegmentDuration)
            )
        }
        segments[index].segment = segment
    }

    /// Border released (V18): stale caches recompute async.
    public func finalizeSegmentEdit(id: UUID) {
        guard let index = segments.firstIndex(where: { $0.id == id }) else { return }
        segments[index].snappedStart = keyframes.last(where: {
            $0 <= segments[index].segment.start + 1e-6
        })
        segments[index].oneLiner = nil
        refreshOneLiner(id: id)
        loadKeyframes(around: segments[index].segment.start)
    }

    // MARK: commands (§C copy menu: quick one-liner | exact script)
    // All ffprobe work runs detached (V16/§B.4); results land back on main.

    private func refreshOneLiner(id: UUID) {
        guard let fileURL, let tools,
              let ui = segments.first(where: { $0.id == id }) else { return }
        let segment = ui.segment
        let output = outputURL(for: id)
        Task.detached {
            let probe = FFprobe(ffprobeURL: tools.ffprobe)
            guard let snapped = try? KeyframeIndex.previousKeyframe(
                in: fileURL, at: segment.start, probe: probe
            ) else { return }
            let text = CommandText.snapOneLiner(
                input: fileURL, snappedStart: snapped, end: segment.end, output: output
            )
            await MainActor.run {
                guard let index = self.segments.firstIndex(where: { $0.id == id }) else { return }
                self.segments[index].snappedStart = snapped
                self.segments[index].oneLiner = text
            }
        }
    }

    /// Computes the smart-cut script off-main, then hands it to `deliver`
    /// on the main actor (e.g. the clipboard).
    public func smartScript(for ui: UISegment, deliver: @escaping @MainActor (String) -> Void) {
        guard let fileURL, let tools, let info,
              let video = info.videoStreams.first else { return }
        let segment = ui.segment
        let output = outputURL(for: ui.id)
        Task.detached {
            let probe = FFprobe(ffprobeURL: tools.ffprobe)
            guard let keyframe = try? KeyframeIndex.nextKeyframe(
                in: fileURL, at: segment.start, probe: probe
            ) else { return }
            let plan = SmartCutPlan.plan(
                input: fileURL, segment: segment, nextKeyframe: keyframe,
                video: video, mediaInfo: info, output: output,
                scratchDirectory: FileManager.default.temporaryDirectory
            )
            let text = CommandText.smartScript(plan: plan)
            await MainActor.run { deliver(text) }
        }
    }

    private func outputURL(for id: UUID) -> URL {
        let index = segments.firstIndex(where: { $0.id == id }) ?? 0
        return segmentOutputURL(input: fileURL!, index: index, outputDirectory: outputDirectory)
    }

    // MARK: plan (V24)

    /// Build a portable plan from the current segments. Command per segment is
    /// the keyframe-snap one-liner (self-contained; consumers can also apply
    /// frame-exact from start/end).
    public func makePlan() -> CutterPlan? {
        guard let fileURL, let info else { return nil }
        let dir = outputDirectory
        let planSegments = segments.enumerated().map { index, ui -> CutterPlan.PlanSegment in
            let output = segmentOutputURL(input: fileURL, index: index, outputDirectory: dir)
            let snapped = ui.snappedStart ?? ui.segment.start
            let command = CommandText.snapOneLiner(
                input: fileURL, snappedStart: snapped, end: ui.segment.end, output: output
            )
            return CutterPlan.PlanSegment(
                start: ui.segment.start, end: ui.segment.end,
                mode: smartCutEnabled ? "smart" : "snap",
                output: output.lastPathComponent, command: command
            )
        }
        return CutterPlan(
            source: fileURL.path, duration: info.duration,
            outputDirectory: (dir ?? fileURL.deletingLastPathComponent()).path,
            segments: planSegments
        )
    }

    // MARK: export

    public func export() {
        export(jobs: Array(segments.enumerated()))
    }

    /// Right-click "Export this segment" — one job, keeps its list index name.
    public func exportSegment(id: UUID) {
        guard let index = segments.firstIndex(where: { $0.id == id }) else { return }
        export(jobs: [(index, segments[index])])
    }

    private func export(jobs enumeratedJobs: [(offset: Int, element: UISegment)]) {
        guard let fileURL, let tools, let info else { return }
        let jobs = enumeratedJobs
        let smart = smartCutEnabled
        let outputDir = outputDirectory
        warnings = []
        exportedFiles = []
        exporting = true

        // V14 up front: nothing spawns if any segment is invalid
        for (_, ui) in jobs {
            do {
                try CutterCore.validate(ui.segment, duration: info.duration)
            } catch {
                errorMessage = error.localizedDescription
                exporting = false
                return
            }
        }

        // V23: create the output directory if it doesn't exist yet
        if let outputDir {
            do {
                try FileManager.default.createDirectory(
                    at: outputDir, withIntermediateDirectories: true)
            } catch {
                errorMessage = "cannot create output directory: \(error.localizedDescription)"
                exporting = false
                return
            }
        }

        Task.detached {
            var warnings: [String] = []
            var outputs: [URL] = []
            var failure: String?
            for (index, ui) in jobs {
                let output = segmentOutputURL(input: fileURL, index: index, outputDirectory: outputDir)
                do {
                    if smart {
                        let cutter = SmartCut(tools: tools)
                        let result = try cutter.cut(
                            input: fileURL, segment: ui.segment, info: info, output: output
                        )
                        if case .fellBack(let risk, _) = result.outcome {
                            warnings.append(risk.warningText)  // V4: visible, never silent
                        } else {
                            // §C: AAC seam clicks are a known limitation — say so
                            warnings.append(
                                "segment \(index + 1): frame-exact cut may carry a tiny audio click at the seam (AAC priming — known limitation)")
                        }
                    } else {
                        let cutter = SnapCut(tools: tools)
                        let result = try cutter.cut(
                            input: fileURL, segment: ui.segment,
                            mediaDuration: info.duration, output: output
                        )
                        if abs(result.snappedStart - ui.segment.start) > 1e-6 {
                            warnings.append(
                                "segment \(index + 1): start snapped to keyframe \(formatTime(result.snappedStart))")
                        }
                    }
                    outputs.append(output)
                } catch {
                    failure = error.localizedDescription
                    break
                }
            }
            let finalWarnings = warnings
            let finalOutputs = outputs
            let finalFailure = failure
            await MainActor.run {
                self.warnings = finalWarnings
                self.exportedFiles = finalOutputs
                self.errorMessage = finalFailure
                self.exporting = false
            }
        }
    }
}
