import SwiftUI
import AVFoundation
import UniformTypeIdentifiers
import CutterCore

struct ContentView: View {
    @State private var model = ProjectModel()
    @State private var player: AVPlayer?
    @State private var currentTime: Double = 0
    @State private var timeObserver: Any?
    @State private var showOpenPanel = false
    // chase-throttle: at most one in-flight seek; latest wins (smooth scrub)
    @State private var pendingSeek: Double?
    @State private var isSeeking = false
    // scrub audio: sample-accurate, pitch-locked, motion-gated (AudioScrubber).
    // The visible player stays paused and only frame-steps via seeks.
    @State private var audioScrubber = AudioScrubber()
    @State private var scrubActive = false
    // playback / transport
    @State private var isPlaying = false
    @State private var volume: Double = 1
    @State private var loopSegmentID: UUID?
    @State private var boundaryObserver: Any?
    @State private var keyMonitor: Any?
    @State private var window: NSWindow?
    /// Segments to restore after a plan's source video finishes loading.
    @State private var pendingPlanSegments: [Segment] = []
    /// Approx height of everything below the video (timeline, transport,
    /// segment list, footer, paddings) — used to size the window to the video.
    static let chromeHeight: Double = 360

    var body: some View {
        VStack(spacing: 12) {
            if let player {
                PlayerLayerView(player: player)
                    .frame(minHeight: 240, maxHeight: .infinity)
                transportBar
            } else {
                ContentUnavailableView(
                    "Drop a video or press Open",
                    systemImage: "film",
                    description: Text("mp4 / mov — cut segments losslessly")
                )
                .frame(minHeight: 240, maxHeight: .infinity)
            }

            if model.duration > 0 {
                TimelineView(
                    duration: model.duration,
                    segments: model.segments,
                    waveform: model.waveform,
                    currentTime: currentTime,
                    isPlaying: isPlaying,
                    onDragComplete: { start, end in
                        model.addSegment(start: start, end: end)
                    },
                    onScrub: { time in scrub(to: time) },
                    onScrubEnded: { endScrub() },
                    onVisibleRangeChanged: { center in
                        model.loadKeyframes(around: center)
                    },
                    selectedID: model.selectedSegmentID,
                    segmentActions: SegmentActions(
                        onSelect: { model.selectedSegmentID = $0 },
                        onResize: { id, isStart, time in
                            if isStart {
                                model.updateSegment(id: id, start: time)
                            } else {
                                model.updateSegment(id: id, end: time)
                            }
                        },
                        onResizeEnd: { model.finalizeSegmentEdit(id: $0) },
                        onDelete: { model.removeSegment($0) },
                        onCopyCommand: { ui in
                            if let text = ui.oneLiner { copyToClipboard(text) }
                        },
                        onCopyScript: { ui in
                            model.smartScript(for: ui) { copyToClipboard($0) }
                        },
                        onExportOne: { model.exportSegment(id: $0) }
                    )
                )
                .padding(.horizontal)
            }

            segmentList

            footer
        }
        .padding(.bottom, 10)
        .frame(minWidth: 640, minHeight: 560)
        .background(WindowAccessor { window = $0 })
        .onAppear { installKeyMonitor() }
        .onDisappear { removeKeyMonitor() }
        .toolbar {
            ToolbarItem {
                Button("Open…") { showOpenPanel = true }
            }
            if model.duration > 0 {
                ToolbarItem {
                    Button("Output…") { chooseOutputDirectory() }
                        .help(model.outputDirectory?.path ?? "")
                }
                ToolbarItem {
                    Button(model.exporting ? "Exporting…" : "Export segments") {
                        model.export()
                    }
                    .disabled(model.segments.isEmpty || model.exporting)
                }
                ToolbarItem {
                    Button("Export plan") { exportPlan() }
                        .disabled(model.segments.isEmpty)
                }
                ToolbarItem {
                    Button("Open plan…") { openPlan() }
                }
            }
        }
        .fileImporter(
            isPresented: $showOpenPanel,
            // broad: exact video UTIs disable most files (tiny hit targets);
            // the probe rejects anything ffmpeg can't read with a clear error
            allowedContentTypes: [.movie, .video, .audiovisualContent, .mpeg4Movie, .quickTimeMovie, .data]
        ) { result in
            if case .success(let url) = result {
                _ = url.startAccessingSecurityScopedResource()
                load(url)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            _ = providers.first?.loadObject(ofClass: URL.self) { url, _ in
                if let url { Task { @MainActor in openIncoming(url) } }
            }
            return true
        }
        // Finder double-click, `open -a Cutter <file>`, Raycast "Open With"
        .onOpenURL { url in openIncoming(url) }
        .onAppear {
            // `swift run CutterApp <file> [--seg A-B …]` opens directly and
            // pre-adds segments — exercises the full UI path in smoke tests
            let args = Array(CommandLine.arguments.dropFirst())
            guard let path = args.first else { return }
            load(URL(fileURLWithPath: path))
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1))  // wait for async probe
                for (flag, value) in zip(args.dropFirst(), args.dropFirst(2))
                where flag == "--seg" {
                    if let seg = try? parseSegment(value) {
                        model.addSegment(start: seg.start, end: seg.end)
                    }
                }
            }
        }
    }

    var transportBar: some View {
        HStack(spacing: 14) {
            Button { togglePlay() } label: {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
            }
            .help("Play/pause (space)")

            Button { step(-1) } label: { Image(systemName: "backward.frame.fill") }
                .help("Step back one frame (,)")
            Button { step(1) } label: { Image(systemName: "forward.frame.fill") }
                .help("Step forward one frame (.)")

            Text("\(formatTime(currentTime)) / \(formatTime(model.duration))")
                .font(.body.monospaced())
                .foregroundStyle(.secondary)

            Spacer()

            Image(systemName: "speaker.fill").foregroundStyle(.secondary)
            Slider(value: $volume, in: 0...1)
                .frame(width: 90)
                .onChange(of: volume) { _, v in player?.volume = Float(v) }
        }
        .buttonStyle(.borderless)
        .controlSize(.large)
        .padding(.horizontal)
    }

    var segmentList: some View {
        List {
            ForEach(model.segments) { ui in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("\(formatTime(ui.segment.start)) → \(formatTime(ui.segment.end))")
                            .font(.system(.body, design: .monospaced))
                        Spacer()
                        // §C copy menu: quick one-liner | exact smart script
                        Button("Copy command") {
                            if let text = ui.oneLiner { copyToClipboard(text) }
                        }
                        .disabled(ui.oneLiner == nil)
                        Button("Copy exact script") {
                            model.smartScript(for: ui) { copyToClipboard($0) }
                        }
                        Button(role: .destructive) {
                            model.removeSegment(ui.id)
                        } label: {
                            Image(systemName: "trash")
                        }
                    }
                    if let command = ui.oneLiner {
                        Text(command)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .textSelection(.enabled)
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .frame(minHeight: 120, maxHeight: 220)
    }

    @ViewBuilder
    var footer: some View {
        if !model.waveformStatus.isEmpty {
            Label(model.waveformStatus, systemImage: "waveform.slash")
                .foregroundStyle(.secondary)
                .font(.callout)
        }
        if let error = model.errorMessage {
            Label(error, systemImage: "xmark.octagon")
                .foregroundStyle(.red)
        }
        ForEach(model.warnings, id: \.self) { warning in
            Label(warning, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
                .font(.callout)
        }
        if !model.exportedFiles.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Label("exported \(model.exportedFiles.count) segment(s)", systemImage: "checkmark.circle")
                    .foregroundStyle(.green)
                ForEach(model.exportedFiles, id: \.self) { file in
                    HStack(spacing: 6) {
                        Button(file.lastPathComponent) {
                            NSWorkspace.shared.open(file)  // open in default player
                        }
                        .buttonStyle(.link)
                        Button {
                            NSWorkspace.shared.activateFileViewerSelecting([file])
                        } label: {
                            Image(systemName: "folder")
                        }
                        .buttonStyle(.borderless)
                        .help("Reveal in Finder")
                    }
                    .font(.callout)
                }
            }
        }
    }

    func load(_ url: URL) {
        Task { await audioScrubber.load(url: url) }  // hi-fi PCM for scrubbing
        model.open(url) { ready in
            guard ready else { return }
            let player = AVPlayer(url: url)
            player.volume = Float(volume)
            if let observer = timeObserver {
                self.player?.removeTimeObserver(observer)
            }
            timeObserver = player.addPeriodicTimeObserver(
                forInterval: CMTime(seconds: 0.05, preferredTimescale: 600), queue: .main
            ) { time in
                Task { @MainActor in
                    // while scrubbing, the drag owns the playhead
                    if !scrubActive { currentTime = time.seconds }
                }
            }
            self.player = player
            self.isPlaying = false
            self.fitWindowToVideo()
            // restore plan segments once the source is open
            if !pendingPlanSegments.isEmpty {
                for seg in pendingPlanSegments { model.addSegment(start: seg.start, end: seg.end) }
                pendingPlanSegments = []
            }
        }
    }

    /// Resize the window to fit the opened video, scaled down if it exceeds
    /// the screen. Keeps the window's top-left anchored.
    func fitWindowToVideo() {
        guard let window,
              let video = model.info?.videoStreams.first,
              let screen = (window.screen ?? NSScreen.main)?.visibleFrame else { return }
        let size = WindowFit.contentSize(
            videoWidth: Double(video.width), videoHeight: Double(video.height),
            chromeHeight: Self.chromeHeight,
            screen: CGSize(width: screen.width, height: screen.height)
        )
        let topLeft = CGPoint(x: window.frame.minX, y: window.frame.maxY)
        window.setContentSize(size)
        window.setFrameTopLeftPoint(topLeft)
    }

    // MARK: transport (V21, V22)

    func togglePlay() {
        guard let player else { return }
        if isPlaying { pausePlayback(); return }

        // segment selected → loop it (smart entry); else play whole video
        if let id = model.selectedSegmentID,
           let ui = model.segments.first(where: { $0.id == id }) {
            loopSegmentID = id
            let entry = PlaybackLogic.loopEntry(playhead: currentTime, segment: ui.segment)
            installBoundaryObserver(for: ui.segment)
            player.seek(to: cm(entry), toleranceBefore: .zero, toleranceAfter: .zero)
        } else {
            loopSegmentID = nil
            removeBoundaryObserver()
        }
        player.play()
        isPlaying = true
    }

    func pausePlayback() {
        player?.pause()
        isPlaying = false
        removeBoundaryObserver()
        loopSegmentID = nil
    }

    func step(_ direction: Int) {
        guard let player else { return }
        pausePlayback()
        let fps = model.info?.videoStreams.first?.avgFrameRate?.doubleValue
            ?? model.info?.videoStreams.first?.rFrameRate?.doubleValue ?? 30
        let target = PlaybackLogic.frameStep(
            playhead: currentTime, direction: direction, fps: fps, duration: model.duration
        )
        currentTime = target
        player.seek(to: cm(target), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    /// Loop wrap: at segment end, jump back to segment start (V21).
    private func installBoundaryObserver(for segment: Segment) {
        removeBoundaryObserver()
        guard let player else { return }
        boundaryObserver = player.addBoundaryTimeObserver(
            forTimes: [NSValue(time: cm(segment.end))], queue: .main
        ) {
            Task { @MainActor in
                guard loopSegmentID != nil else { return }
                player.seek(to: cm(segment.start), toleranceBefore: .zero, toleranceAfter: .zero)
            }
        }
    }

    private func removeBoundaryObserver() {
        if let boundaryObserver { player?.removeTimeObserver(boundaryObserver) }
        boundaryObserver = nil
    }

    private func cm(_ seconds: Double) -> CMTime {
        CMTime(seconds: max(0, seconds), preferredTimescale: 600)
    }

    // MARK: window-level keys (space / , / .)

    func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // ignore when a text field is editing
            if event.window?.firstResponder is NSTextView { return event }
            switch event.charactersIgnoringModifiers {
            case " ": togglePlay(); return nil
            case ",": step(-1); return nil
            case ".": step(1); return nil
            default: return event
            }
        }
    }

    func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    func copyToClipboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    // MARK: output dir + plan (V23, V24)

    func chooseOutputDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = model.outputDirectory
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url {
            model.outputDirectoryOverride = url
        }
    }

    func exportPlan() {
        guard let plan = model.makePlan(), let fileURL = model.fileURL else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue =
            fileURL.deletingPathExtension().lastPathComponent + ".cutter.json"
        panel.directoryURL = model.outputDirectory?.deletingLastPathComponent()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try plan.encoded().write(to: url)
            model.errorMessage = nil
        } catch {
            model.errorMessage = "cannot write plan: \(error.localizedDescription)"
        }
    }

    func openPlan() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.canChooseFiles = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        loadPlan(from: url)
    }

    /// A file arrived from Finder / `open` / Raycast — route by extension:
    /// `.json` → load as a plan, anything else → load as a video.
    func openIncoming(_ url: URL) {
        _ = url.startAccessingSecurityScopedResource()
        if url.pathExtension.lowercased() == "json" {
            loadPlan(from: url)
        } else {
            load(url)
        }
    }

    func loadPlan(from url: URL) {
        do {
            let plan = try CutterPlan.decode(Data(contentsOf: url))
            let source = URL(fileURLWithPath: plan.source)
            guard FileManager.default.fileExists(atPath: source.path) else {
                model.errorMessage = "plan source not found: \(plan.source)"
                return
            }
            pendingPlanSegments = plan.segments.map { Segment(start: $0.start, end: $0.end) }
            load(source)  // builds the player; segments applied in load's ready cb
        } catch {
            model.errorMessage = "cannot load plan: \(error.localizedDescription)"
        }
    }

    /// Frame follows the cursor (paused, .zero-tolerance chase seeks —
    /// rdar://44904505). Audio is scrubbed sample-accurately by AudioScrubber,
    /// which is itself motion-gated (a plain click makes no sound).
    func scrub(to time: Double) {
        if !scrubActive {
            scrubActive = true
            player?.pause()  // video never free-runs while marking
        }
        audioScrubber.scrub(to: time)
        pendingSeek = time
        currentTime = time  // playhead tracks the cursor immediately
        pumpSeek()
    }

    func endScrub() {
        guard scrubActive else { return }
        scrubActive = false
        audioScrubber.end()
    }

    func pumpSeek() {
        guard !isSeeking, let target = pendingSeek, let player else { return }
        pendingSeek = nil
        isSeeking = true
        player.seek(
            to: CMTime(seconds: target, preferredTimescale: 600),
            toleranceBefore: .zero, toleranceAfter: .zero
        ) { _ in
            Task { @MainActor in
                isSeeking = false
                pumpSeek()  // chase the latest requested position
            }
        }
    }
}
