import SwiftUI
import CutterCore

/// Timeline strip: waveform, keyframe marks, segments, drag-to-select.
/// Zoom: ⌘+scroll / pinch anchored at the cursor, +/− buttons, ⌘= ⌘− ⌘0.
/// Pan: horizontal scroll (free pan — detaches from the playhead;
/// playback re-attaches).
/// Per-segment actions surfaced by the timeline (selection, resize, menu).
struct SegmentActions {
    var onSelect: (UUID?) -> Void = { _ in }
    var onResize: (UUID, _ isStart: Bool, _ time: Double) -> Void = { _, _, _ in }
    var onResizeEnd: (UUID) -> Void = { _ in }
    var onDelete: (UUID) -> Void = { _ in }
    var onCopyCommand: (UISegment) -> Void = { _ in }
    var onCopyScript: (UISegment) -> Void = { _ in }
    var onExportOne: (UUID) -> Void = { _ in }
}

struct TimelineView: View {
    let duration: Double
    let segments: [UISegment]
    let waveform: WaveformData
    let currentTime: Double
    let isPlaying: Bool
    let onDragComplete: (Double, Double) -> Void
    /// Continuous scrub while clicking/dragging — video follows the marking.
    let onScrub: (Double) -> Void
    /// Drag released — host stops scrub audio.
    var onScrubEnded: () -> Void = {}
    /// Zoomed/panned — host should load keyframes around the new center.
    var onVisibleRangeChanged: (Double) -> Void = { _ in }
    var selectedID: UUID?
    var segmentActions = SegmentActions()

    @Environment(\.isSnapshotRendering) private var isSnapshotRendering

    @State private var zoom: Double = 1
    /// Free-pan position; nil = follow the playhead.
    @State private var panOffset: Double?
    @State private var pinchBaseZoom: Double?
    @State private var dragStart: Double?
    @State private var dragCurrent: Double?
    /// Decided on the first drag tick: border resize vs marking.
    @State private var dragMode: DragMode?
    /// Border grabs keep their offset — a click near a border must not
    /// teleport it to the cursor.
    @State private var resizeGrabOffset: Double = 0

    enum DragMode: Equatable {
        case scrub                            // plain drag: seek + audio only
        case mark                             // Ctrl+drag: create a segment
        case resize(id: UUID, isStart: Bool)  // border drag
    }

    static let maxZoom: Double = 64
    static let borderGrabZone: CGFloat = 5  // ±px (§CONTEXT: Border)

    /// Nearest segment border within the grab zone of `x` — nearest wins.
    func borderHit(at x: CGFloat, width: CGFloat) -> (id: UUID, isStart: Bool)? {
        var best: (UUID, Bool, CGFloat)?
        for ui in segments {
            for (isStart, time) in [(true, ui.segment.start), (false, ui.segment.end)] {
                let distance = abs(xPosition(time, width) - x)
                if distance <= Self.borderGrabZone && distance < (best?.2 ?? .infinity) {
                    best = (ui.id, isStart, distance)
                }
            }
        }
        return best.map { ($0.0, $0.1) }
    }

    /// Topmost (last-added) segment whose body contains `time`.
    func segmentHit(at time: Double) -> UUID? {
        segments.last { $0.segment.start <= time && time <= $0.segment.end }?.id
    }

    // MARK: visible window (zoom + pan aware mapping)

    var visibleDuration: Double { duration / zoom }

    var visibleStart: Double {
        guard duration > 0, zoom > 1 else { return 0 }
        let limit = duration - visibleDuration
        if let pan = panOffset {
            return min(max(0, pan), limit)
        }
        return min(max(0, currentTime - visibleDuration / 2), limit)
    }

    private func xPosition(_ time: Double, _ width: CGFloat) -> CGFloat {
        visibleDuration > 0
            ? CGFloat((time - visibleStart) / visibleDuration) * width : 0
    }

    private func timeAt(_ x: CGFloat, _ width: CGFloat) -> Double {
        visibleDuration > 0
            ? visibleStart + Double(x / width) * visibleDuration : 0
    }

    // MARK: zoom & pan actions

    /// Zooms keeping the time at `anchorFraction` of the strip fixed.
    private func zoomAt(anchorFraction: Double, factor: Double) {
        let anchorTime = visibleStart + anchorFraction * visibleDuration
        zoom = min(Self.maxZoom, max(1, zoom * factor))
        if zoom <= 1 {
            panOffset = nil
        } else {
            panOffset = anchorTime - anchorFraction * visibleDuration
        }
        onVisibleRangeChanged(visibleStart + visibleDuration / 2)
    }

    private func panBy(fraction: Double) {
        guard zoom > 1 else { return }
        panOffset = visibleStart + fraction * visibleDuration
        onVisibleRangeChanged(visibleStart + visibleDuration / 2)
    }

    private func zoomCentered(_ factor: Double) {
        zoomAt(anchorFraction: 0.5, factor: factor)
    }

    private func fit() {
        zoom = 1
        panOffset = nil
        onVisibleRangeChanged(duration / 2)
    }

    var body: some View {
        VStack(spacing: 4) {
            if zoom > 1 {
                overview
            }
            strip
            controls
        }
        .onChange(of: isPlaying) { _, playing in
            // playback re-attaches follow — but not for scrub audio mid-drag
            if playing && dragMode == nil { panOffset = nil }
        }
    }

    /// Minimap: whole file at a glance — visible window, playhead, segments.
    /// Drag to pan the zoomed view.
    var overview: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let fx = { (t: Double) in
                duration > 0 ? CGFloat(t / duration) * width : 0
            }

            ZStack(alignment: .leading) {
                Rectangle().fill(.quaternary.opacity(0.5))

                // whole-file waveform, coarse
                Canvas { context, size in
                    let slice = waveform.visibleSlice(
                        from: 0, to: duration, totalDuration: duration,
                        maxPoints: max(2, Int(size.width))
                    )
                    guard let channel = slice.channels.first else { return }
                    let midY = size.height / 2
                    var path = Path()
                    path.move(to: CGPoint(x: 0, y: midY))
                    let stepX = size.width / CGFloat(max(1, channel.peaks.count - 1))
                    for (i, peak) in channel.peaks.enumerated() {
                        path.addLine(to: CGPoint(
                            x: CGFloat(i) * stepX,
                            y: midY - max(0.5, CGFloat(peak) * size.height * 0.45)
                        ))
                    }
                    for (i, peak) in channel.peaks.enumerated().reversed() {
                        path.addLine(to: CGPoint(
                            x: CGFloat(i) * stepX,
                            y: midY + max(0.5, CGFloat(peak) * size.height * 0.45)
                        ))
                    }
                    path.closeSubpath()
                    context.fill(path, with: .color(.teal.opacity(0.5)))
                }

                // segments
                ForEach(segments) { ui in
                    Rectangle()
                        .fill(.blue.opacity(0.4))
                        .frame(width: max(1, fx(ui.segment.end) - fx(ui.segment.start)))
                        .offset(x: fx(ui.segment.start))
                }

                // visible window
                Rectangle()
                    .strokeBorder(.primary.opacity(0.7), lineWidth: 1.5)
                    .background(Rectangle().fill(.primary.opacity(0.08)))
                    .frame(width: max(4, fx(visibleDuration)))
                    .offset(x: fx(visibleStart))

                // playhead
                Rectangle()
                    .fill(.red)
                    .frame(width: 1.5)
                    .offset(x: fx(currentTime))
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let t = Double(value.location.x / width) * duration
                        panOffset = t - visibleDuration / 2
                    }
            )
        }
        .frame(height: 20)
        .clipShape(RoundedRectangle(cornerRadius: 4))
    }

    var controls: some View {
        HStack(spacing: 8) {
            // always-visible position readout
            Text("▶ \(formatTime(currentTime))")
                .font(.caption.monospaced())
                .foregroundStyle(.red)
            Text("drag = scrub · ⌃drag = mark")
                .font(.caption2)
                .foregroundStyle(.tertiary)
            Text(zoom > 1
                 ? "zoom \(String(format: "%.1f", zoom))× · \(formatTime(visibleStart)) – \(formatTime(visibleStart + visibleDuration))"
                 : "zoom 1×")
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
            Spacer()
            // legend
            HStack(spacing: 10) {
                Label { Text("audio") } icon: {
                    Rectangle().fill(.teal).frame(width: 8, height: 8)
                }
                Label { Text("segment") } icon: {
                    Rectangle().fill(.blue.opacity(0.5)).frame(width: 8, height: 8)
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            .labelStyle(.titleAndIcon)
            Button("−") { zoomCentered(0.5) }
                .keyboardShortcut("-", modifiers: .command)
                .disabled(zoom <= 1)
            Button("+") { zoomCentered(2) }
                .keyboardShortcut("=", modifiers: .command)
                .disabled(zoom >= Self.maxZoom)
            Button("fit") { fit() }
                .keyboardShortcut("0", modifiers: .command)
                .disabled(zoom <= 1)
        }
        .controlSize(.small)
        .padding(.horizontal, 2)
    }

    var strip: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let x = { (t: Double) in xPosition(t, width) }
            let time = { (p: CGFloat) in timeAt(p, width) }

            ZStack(alignment: .leading) {
                Rectangle().fill(.quaternary)

                waveformCanvas

                // committed segments (selected = brighter + outlined)
                ForEach(segments) { ui in
                    let selected = ui.id == selectedID
                    Rectangle()
                        .fill(.blue.opacity(selected ? 0.5 : 0.35))
                        .overlay {
                            if selected {
                                Rectangle().strokeBorder(.blue, lineWidth: 1.5)
                            }
                        }
                        .frame(width: max(2, x(ui.segment.end) - x(ui.segment.start)))
                        .offset(x: x(ui.segment.start))
                        .contextMenu {
                            Button("Export this segment") { segmentActions.onExportOne(ui.id) }
                            Button("Copy command") { segmentActions.onCopyCommand(ui) }
                            Button("Copy exact script") { segmentActions.onCopyScript(ui) }
                            Divider()
                            Button("Delete", role: .destructive) { segmentActions.onDelete(ui.id) }
                        }
                }

                // in-flight drag selection
                if let start = dragStart, let current = dragCurrent {
                    let lo = min(start, current), hi = max(start, current)
                    Rectangle()
                        .fill(.green.opacity(0.4))
                        .frame(width: max(2, x(hi) - x(lo)))
                        .offset(x: x(lo))
                }

                // time ruler (adaptive tick spacing)
                rulerCanvas

                // playhead (or an edge arrow when it's outside the window)
                if currentTime < visibleStart {
                    Image(systemName: "arrowtriangle.left.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                        .frame(maxHeight: .infinity, alignment: .center)
                        .offset(x: 2)
                } else if currentTime > visibleStart + visibleDuration {
                    Image(systemName: "arrowtriangle.right.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                        .padding(.trailing, 2)
                } else {
                    Rectangle()
                        .fill(.red)
                        .frame(width: 2)
                        .offset(x: x(currentTime))
                }
            }
            .background {
                if !isSnapshotRendering {
                    ScrollWheelCatcher(
                        onZoom: { anchor, factor in zoomAt(anchorFraction: anchor, factor: factor) },
                        onPan: { fraction in panBy(fraction: fraction) },
                        // resize cursor zones over visible borders (§CONTEXT: Border)
                        borderXs: segments.flatMap { [$0.segment.start, $0.segment.end] }
                            .filter { $0 >= visibleStart && $0 <= visibleStart + visibleDuration }
                            .map { x($0) }
                    )
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if dragMode == nil {
                            if let hit = borderHit(at: value.startLocation.x, width: width) {
                                dragMode = .resize(id: hit.id, isStart: hit.isStart)
                                let borderTime = segments.first { $0.id == hit.id }.map {
                                    hit.isStart ? $0.segment.start : $0.segment.end
                                } ?? 0
                                resizeGrabOffset = borderTime - time(value.startLocation.x)
                            } else if NSEvent.modifierFlags.contains(.control) {
                                dragMode = .mark  // Ctrl+drag marks a segment
                                dragStart = time(value.startLocation.x)
                            } else {
                                dragMode = .scrub  // plain drag = scrub only
                            }
                        }
                        let current = time(value.location.x)
                        switch dragMode {
                        case .resize(let id, let isStart):
                            segmentActions.onResize(id, isStart, current + resizeGrabOffset)
                            onScrub(current + resizeGrabOffset)
                        case .mark:
                            dragCurrent = current
                            onScrub(current)
                        case .scrub, nil:
                            onScrub(current)  // frame + audio follow, no segment
                        }
                    }
                    .onEnded { value in
                        defer { dragStart = nil; dragCurrent = nil; dragMode = nil }
                        onScrubEnded()
                        let end = time(value.location.x)
                        switch dragMode {
                        case .resize(let id, _):
                            segmentActions.onResizeEnd(id)  // V18: caches recompute
                        case .mark:
                            guard let start = dragStart else { return }
                            if abs(end - start) >= 0.05 {
                                onDragComplete(min(start, end), max(start, end))
                            }
                        case .scrub, nil:
                            // click/scrub end: select segment under cursor (or clear)
                            segmentActions.onSelect(segmentHit(at: end))
                        }
                    }
            )
            .simultaneousGesture(
                MagnifyGesture()
                    .onChanged { value in
                        if pinchBaseZoom == nil { pinchBaseZoom = zoom }
                        let target = (pinchBaseZoom ?? 1) * value.magnification
                        zoomAt(anchorFraction: 0.5, factor: target / zoom)
                    }
                    .onEnded { _ in pinchBaseZoom = nil }
            )
        }
        .frame(height: waveform.channels.count > 1 ? 110 : 84)
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    /// Tick marks + time labels along the top edge, spacing adapted to zoom.
    var rulerCanvas: some View {
        Canvas { context, size in
            guard visibleDuration > 0 else { return }
            let steps: [Double] = [0.1, 0.25, 0.5, 1, 2, 5, 10, 15, 30, 60, 120, 300, 600, 1800, 3600]
            let target = visibleDuration * 80 / Double(size.width)  // ~80px per label
            let step = steps.first(where: { $0 >= target }) ?? 3600
            var tick = (visibleStart / step).rounded(.up) * step
            while tick <= visibleStart + visibleDuration {
                let x = CGFloat((tick - visibleStart) / visibleDuration) * size.width
                var line = Path()
                line.move(to: CGPoint(x: x, y: 0))
                line.addLine(to: CGPoint(x: x, y: 6))
                context.stroke(line, with: .color(.secondary.opacity(0.7)), lineWidth: 1)
                context.draw(
                    Text(formatTime(tick))
                        .font(.system(size: 8, design: .monospaced))
                        .foregroundStyle(.secondary),
                    at: CGPoint(x: x + 2, y: 8),
                    anchor: .leading
                )
                tick += step
            }
        }
        .allowsHitTesting(false)
    }

    var waveformCanvas: some View {
        Canvas { context, size in
            // §C: dense buckets, downsampled to pixel density here
            let slice = waveform.visibleSlice(
                from: visibleStart,
                to: visibleStart + visibleDuration,
                totalDuration: duration,
                maxPoints: max(2, Int(size.width * 2))
            )
            guard !slice.isEmpty else { return }
            let channelCount = slice.channels.count
            let bandHeight = size.height / CGFloat(channelCount)

            for (channelIndex, channel) in slice.channels.enumerated() {
                let midY = bandHeight * (CGFloat(channelIndex) + 0.5)
                let amp = bandHeight * 0.46

                func envelope(_ values: [Float]) -> Path {
                    var path = Path()
                    guard values.count > 1 else { return path }
                    let stepX = size.width / CGFloat(values.count - 1)
                    path.move(to: CGPoint(x: 0, y: midY))
                    for (offset, value) in values.enumerated() {
                        path.addLine(to: CGPoint(
                            x: CGFloat(offset) * stepX,
                            y: midY - max(0.75, CGFloat(value) * amp)
                        ))
                    }
                    for (offset, value) in values.enumerated().reversed() {
                        path.addLine(to: CGPoint(
                            x: CGFloat(offset) * stepX,
                            y: midY + max(0.75, CGFloat(value) * amp)
                        ))
                    }
                    path.closeSubpath()
                    return path
                }

                context.fill(envelope(channel.peaks), with: .color(.teal.opacity(0.4)))
                context.fill(envelope(channel.rms), with: .color(.teal.opacity(0.95)))

                var center = Path()
                center.move(to: CGPoint(x: 0, y: midY))
                center.addLine(to: CGPoint(x: size.width, y: midY))
                context.stroke(center, with: .color(.teal.opacity(0.9)), lineWidth: 1)
            }
        }
    }
}
