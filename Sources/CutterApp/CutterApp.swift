import SwiftUI
import CutterCore

@main
struct CutterApp: App {
    init() {
        Self.renderTimelineIfRequested()
    }

    /// Hidden debug hooks, headless-safe (no window needed):
    /// `--render-timeline out.png` — synthetic-data timeline render
    /// `--snapshot <video> out.png` — REAL pipeline: model.open → waveform → render
    @MainActor
    static func renderTimelineIfRequested() {
        let args = CommandLine.arguments

        if let flagIndex = args.firstIndex(of: "--render-timeline"), flagIndex + 1 < args.count {
            let peaks = (0..<1000).map { Float(abs(sin(Double($0) / 30))) }
            let channel = WaveformData.Channel(peaks: peaks, rms: peaks.map { $0 * 0.6 })
            let view = TimelineView(
                duration: 10,
                segments: [UISegment(segment: Segment(start: 3, end: 6))],
                waveform: WaveformData(channels: [channel, channel]),
                currentTime: 1.5,
                isPlaying: false,
                onDragComplete: { _, _ in },
                onScrub: { _ in }
            )
            writePNG(of: view, to: args[flagIndex + 1])
            exit(0)
        }

        if let flagIndex = args.firstIndex(of: "--snapshot"), flagIndex + 2 < args.count {
            let model = ProjectModel()
            model.open(URL(fileURLWithPath: args[flagIndex + 1]))
            let deadline = Date().addingTimeInterval(15)
            // wait for probe; then for waveform only if the file has audio
            while Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.1))
                guard let info = model.info else { continue }
                if info.audioStreams.isEmpty || !model.waveform.isEmpty { break }
            }
            model.addSegment(start: 3, end: 6)
            FileHandle.standardError.write(Data(
                "snapshot: duration=\(model.duration) keyframes=\(model.keyframes.count) waveform=\(model.waveform.channels.map(\.peaks.count))\n".utf8))
            let view = TimelineView(
                duration: model.duration,
                segments: model.segments,
                waveform: model.waveform,
                currentTime: 1.5,
                isPlaying: false,
                onDragComplete: { _, _ in },
                onScrub: { _ in }
            )
            writePNG(of: view, to: args[flagIndex + 2])
            exit(0)
        }
    }

    @MainActor
    static func writePNG(of view: some View, to path: String) {
        let renderer = ImageRenderer(
            content: view.frame(width: 800).padding(4)
                .environment(\.isSnapshotRendering, true)
        )
        renderer.scale = 2
        if let cgImage = renderer.cgImage {
            let rep = NSBitmapImageRep(cgImage: cgImage)
            try? rep.representation(using: .png, properties: [:])?
                .write(to: URL(fileURLWithPath: path))
        }
    }

    /// Executable's own mtime — a stale window is instantly recognizable
    /// because its title shows an old build time.
    static let buildStamp: String = {
        let path = Bundle.main.executablePath ?? CommandLine.arguments[0]
        guard let date = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date else {
            return "?"
        }
        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter.string(from: date)
    }()

    var body: some Scene {
        WindowGroup("Cutter — build \(Self.buildStamp)") {
            ContentView()
        }
    }
}
