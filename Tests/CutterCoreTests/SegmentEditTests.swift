import Testing
import Foundation
@testable import CutterCore

/// V18: resize clamping — never flips, respects media bounds, caches recompute.
@MainActor
@Suite struct SegmentEditTests {
    func loadedModel() async throws -> ProjectModel {
        let model = ProjectModel()
        var ready = false
        model.open(Fixtures.h264TwoSecondGOP) { ready = $0 }
        for _ in 0..<100 where !ready {
            try await Task.sleep(for: .milliseconds(100))
        }
        model.addSegment(start: 3.0, end: 6.0)
        return model
    }

    @Test func startClampsAtOppositeBorderWithoutFlip() async throws {
        let model = try await loadedModel()
        let id = model.segments[0].id
        model.updateSegment(id: id, start: 9.0)  // past end (6.0)
        let segment = model.segments[0].segment
        #expect(abs(segment.start - (6.0 - ProjectModel.minSegmentDuration)) < 1e-9)
        #expect(segment.end == 6.0)  // no flip
    }

    @Test func endClampsToMediaBoundsAndOppositeBorder() async throws {
        let model = try await loadedModel()
        let id = model.segments[0].id
        model.updateSegment(id: id, end: 99)  // beyond duration
        #expect(model.segments[0].segment.end <= model.duration + 1e-9)
        model.updateSegment(id: id, end: 0)   // before start (3.0)
        let segment = model.segments[0].segment
        #expect(abs(segment.end - (3.0 + ProjectModel.minSegmentDuration)) < 1e-9)
        #expect(segment.start == 3.0)
    }

    @Test func startClampsAtZero() async throws {
        let model = try await loadedModel()
        let id = model.segments[0].id
        model.updateSegment(id: id, start: -5)
        #expect(model.segments[0].segment.start == 0)
    }

    @Test func finalizeRecomputesSnapAndCommand() async throws {
        let model = try await loadedModel()
        let id = model.segments[0].id
        // wait for the initial one-liner so we can observe it change
        for _ in 0..<100 where model.segments[0].oneLiner == nil {
            try await Task.sleep(for: .milliseconds(100))
        }
        let before = model.segments[0].oneLiner

        model.updateSegment(id: id, start: 5.0)
        model.finalizeSegmentEdit(id: id)
        for _ in 0..<100 where model.segments[0].oneLiner == nil {
            try await Task.sleep(for: .milliseconds(100))
        }

        let after = try #require(model.segments[0].oneLiner)
        #expect(after != before)
        // start 5.0 snaps to fixture keyframe 4.0 in the recomputed command
        #expect(after.contains("00:00:04.0"))
    }

    @Test func removingSelectedSegmentClearsSelection() async throws {
        let model = try await loadedModel()
        let id = model.segments[0].id
        model.selectedSegmentID = id
        model.removeSegment(id)
        #expect(model.selectedSegmentID == nil)
    }
}
