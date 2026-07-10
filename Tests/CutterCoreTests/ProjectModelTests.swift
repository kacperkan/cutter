import Testing
import Foundation
@testable import CutterCore

/// Exercises the real GUI model path headless — reproduces what the app does
/// on file open without needing a window (§B.5 hunt).
@MainActor
@Suite struct ProjectModelTests {
    @Test func openLoadsInfoKeyframesAndWaveform() async throws {
        let model = ProjectModel()

        var ready: Bool?
        model.open(Fixtures.h264TwoSecondGOP) { ready = $0 }

        // poll until the async open + waveform tasks land (max 10s)
        for _ in 0..<100 where !(ready == true && !model.waveform.isEmpty) {
            try await Task.sleep(for: .milliseconds(100))
        }

        #expect(ready == true)
        #expect(model.errorMessage == nil)
        #expect(model.duration > 9)
        #expect(!model.waveform.isEmpty, "waveform never populated")
        #expect(model.waveform.channels.flatMap(\.peaks).max() == 1.0)  // display-normalized
    }

    @Test func addSegmentComputesOneLiner() async throws {
        let model = ProjectModel()
        var ready = false
        model.open(Fixtures.h264TwoSecondGOP) { ready = $0 }
        for _ in 0..<100 where !ready {
            try await Task.sleep(for: .milliseconds(100))
        }

        model.addSegment(start: 3.0, end: 6.0)
        for _ in 0..<100 where model.segments.first?.oneLiner == nil {
            try await Task.sleep(for: .milliseconds(100))
        }

        let segment = try #require(model.segments.first)
        #expect(segment.oneLiner?.hasPrefix("ffmpeg ") == true)
        #expect(abs((segment.snappedStart ?? -1) - 2.0) < 0.1)
    }
}
