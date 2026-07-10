import Testing
import Foundation
@testable import CutterCore

@Test func planRoundTripsThroughJSON() throws {
    let plan = CutterPlan(
        source: "/videos/clip.mp4", duration: 42.5,
        outputDirectory: "/videos/clip",
        segments: [
            .init(start: 3, end: 6, mode: "smart", output: "clip-seg01.mp4", command: "ffmpeg …"),
            .init(start: 10, end: 12.5, mode: "smart", output: "clip-seg02.mp4", command: "ffmpeg …"),
        ]
    )
    let restored = try CutterPlan.decode(plan.encoded())
    #expect(restored == plan)
    #expect(restored.segments.map(\.start) == [3, 10])
    #expect(restored.segments.map(\.end) == [6, 12.5])
    #expect(restored.source == "/videos/clip.mp4")
}

@Test func planRejectsUnsupportedVersion() throws {
    // hand-craft a future-version document
    let json = """
    {"version": 999, "source": "/x.mp4", "duration": 1,
     "outputDirectory": "/x", "segments": []}
    """.data(using: .utf8)!
    #expect(throws: CutterPlan.LoadError.self) {
        try CutterPlan.decode(json)
    }
}

@Test func planCurrentVersionTagged() throws {
    let plan = CutterPlan(source: "/x.mp4", duration: 1, outputDirectory: "/x", segments: [])
    #expect(plan.version == CutterPlan.currentVersion)
    // decodes back fine at the current version
    _ = try CutterPlan.decode(plan.encoded())
}

@Test func defaultOutputDirectoryIsVideoStemFolder() {
    let dir = defaultOutputDirectory(for: URL(fileURLWithPath: "/videos/my clip.mov"))
    #expect(dir.path == "/videos/my clip")
    // segment output lands inside it
    let seg = segmentOutputURL(
        input: URL(fileURLWithPath: "/videos/my clip.mov"), index: 0, outputDirectory: dir)
    #expect(seg.path == "/videos/my clip/my clip-seg01.mov")
}
