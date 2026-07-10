import SwiftUI
import AppKit

/// True while rendering PNG snapshots — ImageRenderer can't host
/// NSViewRepresentable (draws a ⊘ placeholder), so platform views hide.
private struct SnapshotRenderingKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var isSnapshotRendering: Bool {
        get { self[SnapshotRenderingKey.self] }
        set { self[SnapshotRenderingKey.self] = newValue }
    }
}

/// SwiftUI has no scroll-wheel API — this background view catches wheel
/// events for the timeline (⌘+vertical = zoom at cursor, horizontal = pan)
/// and owns the resize cursor over segment borders via AppKit cursor rects
/// (NSCursor.set() from SwiftUI hover gets reset immediately by AppKit).
struct ScrollWheelCatcher: NSViewRepresentable {
    /// (anchorFractionX 0…1, zoomFactor) — ⌘+scroll
    let onZoom: (Double, Double) -> Void
    /// pan distance as a fraction of the visible width — horizontal scroll
    let onPan: (Double) -> Void
    /// x positions of grabbable segment borders (resize cursor zones)
    var borderXs: [CGFloat] = []

    func makeNSView(context: Context) -> WheelView {
        let view = WheelView()
        view.onZoom = onZoom
        view.onPan = onPan
        view.borderXs = borderXs
        return view
    }

    func updateNSView(_ view: WheelView, context: Context) {
        view.onZoom = onZoom
        view.onPan = onPan
        if view.borderXs != borderXs {
            view.borderXs = borderXs
            view.window?.invalidateCursorRects(for: view)
        }
    }

    final class WheelView: NSView {
        var onZoom: ((Double, Double) -> Void)?
        var onPan: ((Double) -> Void)?
        var borderXs: [CGFloat] = []
        private var monitor: Any?

        override func resetCursorRects() {
            for x in borderXs {
                addCursorRect(
                    CGRect(x: x - 5, y: 0, width: 10, height: bounds.height),
                    cursor: .resizeLeftRight
                )
            }
        }

        // A background sibling never receives scrollWheel — SwiftUI's hosting
        // view consumes it and unhandled events climb the responder chain
        // (ancestors only). A local monitor sees every scroll event first;
        // we claim the ones inside the strip.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil, monitor == nil {
                monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                    guard let self, event.window === self.window else { return event }
                    let location = self.convert(event.locationInWindow, from: nil)
                    guard self.bounds.contains(location) else { return event }
                    return self.handleScroll(event, at: location) ? nil : event
                }
            } else if window == nil, let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }

        // monitor removal handled in viewDidMoveToWindow (window == nil on teardown);
        // deinit can't touch main-actor state under strict concurrency

        /// True when consumed (⌘+vertical = zoom, horizontal = pan).
        private func handleScroll(_ event: NSEvent, at location: CGPoint) -> Bool {
            guard bounds.width > 0 else { return false }
            let deltaY = event.scrollingDeltaY
            let deltaX = event.scrollingDeltaX
            if event.modifierFlags.contains(.command), deltaY != 0 {
                let anchor = location.x / bounds.width
                // ~10% zoom per wheel notch, smooth for trackpads
                onZoom?(Double(anchor), pow(1.01, Double(deltaY) * 2))
                return true
            }
            if abs(deltaX) > abs(deltaY), deltaX != 0 {
                onPan?(Double(-deltaX / bounds.width))
                return true
            }
            return false
        }
    }
}
