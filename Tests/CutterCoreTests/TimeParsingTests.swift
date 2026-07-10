import Testing
import Foundation
@testable import CutterCore

@Test func parsesPlainSecondsAndTimecodes() throws {
    #expect(try parseTime("83.5") == 83.5)
    #expect(try parseTime("1:23.5") == 83.5)
    #expect(try parseTime("01:01:01.500") == 3661.5)
}

@Test func rejectsGarbageTimes() {
    #expect(throws: TimeParseError.self) { try parseTime("abc") }
    #expect(throws: TimeParseError.self) { try parseTime("1:2:3:4") }
    #expect(throws: TimeParseError.self) { try parseTime("") }
}

@Test func parsesSegments() throws {
    let seg = try parseSegment("1:23.5-2:34")
    #expect(seg.start == 83.5)
    #expect(seg.end == 154)
    #expect(throws: TimeParseError.self) { try parseSegment("5") }
    #expect(throws: TimeParseError.self) { try parseSegment("1-2-3") }
}

@Test func segmentOutputNaming() {
    // nil directory → default stem folder beside the video (V23)
    let url = segmentOutputURL(
        input: URL(fileURLWithPath: "/videos/clip.mov"), index: 0, outputDirectory: nil
    )
    #expect(url.path == "/videos/clip/clip-seg01.mov")
    let custom = segmentOutputURL(
        input: URL(fileURLWithPath: "/videos/clip.mov"), index: 11,
        outputDirectory: URL(fileURLWithPath: "/tmp/out")
    )
    #expect(custom.path == "/tmp/out/clip-seg12.mov")
}
