import Testing
import Foundation
@testable import CutterCore

@Suite struct FFprobeIntegrationTests {
    let probe = FFprobe(ffprobeURL: Fixtures.tools.ffprobe)
    let file = Fixtures.h264TwoSecondGOP

    @Test func probesGeneratedFixture() throws {
        let info = try probe.probe(file)
        let video = try #require(info.videoStreams.first)
        #expect(video.codecName == "h264")
        #expect(video.width == 640)
        #expect(!video.hasDolbyVision)
        #expect(info.audioStreams.first?.codecName == "aac")
        #expect(abs(info.duration - 10.0) < 0.5)
    }

    @Test func keyframesEveryTwoSeconds() throws {
        let frames = try probe.keyframes(in: file, from: 0, to: 10)
        #expect(frames.count >= 4)
        for (a, b) in zip(frames, frames.dropFirst()) {
            #expect(abs((b - a) - 2.0) < 0.1)
        }
    }

    @Test func nextAndPreviousKeyframeAroundMidpoint() throws {
        let next = try #require(try KeyframeIndex.nextKeyframe(in: file, at: 3.0, probe: probe))
        let prev = try #require(try KeyframeIndex.previousKeyframe(in: file, at: 3.0, probe: probe))
        #expect(abs(next - 4.0) < 0.1)
        #expect(abs(prev - 2.0) < 0.1)
    }

    @Test func exactKeyframeIsItsOwnNeighbor() throws {
        let atZero = try #require(try KeyframeIndex.previousKeyframe(in: file, at: 0.0, probe: probe))
        #expect(atZero == 0.0)
    }
}
