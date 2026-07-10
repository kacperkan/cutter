import Testing
@testable import CutterCore

@Test func segmentDuration() {
    let seg = Segment(start: 1.5, end: 4.0)
    #expect(seg.duration == 2.5)
}
