import Testing
import Foundation
@testable import CutterCore

private func video(
    pixFmt: String = "yuv420p", bits: Int? = nil,
    transfer: String? = nil, primaries: String? = nil,
    dovi: Bool = false, doviProfile: Int? = nil,
    r: String = "24/1", avg: String = "24/1"
) -> VideoStreamInfo {
    VideoStreamInfo(
        index: 0, codecName: "h264", width: 640, height: 360,
        pixFmt: pixFmt, bitsPerRawSample: bits,
        colorTransfer: transfer, colorPrimaries: primaries,
        rFrameRate: Rational(r), avgFrameRate: Rational(avg),
        timeBase: Rational("1/12288"), bitRate: nil, level: nil,
        hasBFrames: 0, hasDolbyVision: dovi, dolbyVisionProfile: doviProfile, startTime: nil
    )
}

@Test func sdr8BitCFRisNotRisky() {
    #expect(RiskDetector.staticReasons(video: video()).isEmpty)
    #expect(!RiskDetector.rateFieldsMismatch(video: video()))
}

@Test func hdrPQDetected() {
    let reasons = RiskDetector.staticReasons(video: video(transfer: "smpte2084"))
    #expect(reasons.contains(.hdr(transfer: "smpte2084")))
}

@Test func hlgDetected() {
    let reasons = RiskDetector.staticReasons(video: video(transfer: "arib-std-b67"))
    #expect(reasons.contains(.hdr(transfer: "arib-std-b67")))
}

@Test func bt2020PrimariesAloneDetected() {
    let reasons = RiskDetector.staticReasons(video: video(primaries: "bt2020"))
    #expect(reasons.contains(.wideGamut))
}

@Test func tenBitDetectedFromEitherField() {
    // §R.8: bits_per_raw_sample may be unset — pix_fmt name must suffice
    #expect(RiskDetector.staticReasons(video: video(pixFmt: "yuv420p10le"))
        .contains(.tenBit))
    #expect(RiskDetector.staticReasons(video: video(bits: 10))
        .contains(.tenBit))
}

@Test func dolbyVisionDetectedWithProfile() {
    let reasons = RiskDetector.staticReasons(video: video(dovi: true, doviProfile: 5))
    #expect(reasons.contains(.dolbyVision(profile: 5)))
}

@Test func ntscRateAloneIsNotVFR() {
    // 23.976 false-positive guard (V15): rate mismatch alone must not flag VFR
    let v = video(r: "24/1", avg: "24000/1001")
    #expect(RiskDetector.rateFieldsMismatch(video: v))
    let uniform = (0..<100).map { Double($0) / 23.976 }
    #expect(!RiskDetector.packetDeltasVary(uniform))
}

@Test func irregularDeltasConfirmVFR() {
    var t = 0.0
    var times: [Double] = []
    for i in 0..<100 {
        times.append(t)
        t += (i % 3 == 0) ? 0.100 : 0.033
    }
    #expect(RiskDetector.packetDeltasVary(times))
}

@Suite struct RiskDetectorIntegrationTests {
    let probe = FFprobe(ffprobeURL: Fixtures.tools.ffprobe)

    @Test func cfrFixtureAssessedSafe() throws {
        let info = try probe.probe(Fixtures.h264TwoSecondGOP)
        let video = try #require(info.videoStreams.first)
        let assessment = try RiskDetector.assess(
            file: Fixtures.h264TwoSecondGOP, video: video, probe: probe
        )
        #expect(!assessment.isRisky)
    }

    @Test func tenBitHDRFixtureAssessedRisky() throws {
        let file = Fixtures.generate(name: "hevc-10bit-hdr.mp4", args: [
            "-f", "lavfi", "-i", "testsrc2=duration=3:size=320x180:rate=24",
            "-c:v", "libx265", "-pix_fmt", "yuv420p10le",
            "-x265-params", "colorprim=bt2020:transfer=smpte2084:colormatrix=bt2020nc",
            "-tag:v", "hvc1",
        ])
        let info = try probe.probe(file)
        let video = try #require(info.videoStreams.first)
        let assessment = try RiskDetector.assess(file: file, video: video, probe: probe)
        #expect(assessment.isRisky)
        #expect(assessment.reasons.contains(.tenBit))
        #expect(assessment.reasons.contains(.hdr(transfer: "smpte2084")))
        #expect(assessment.warningText.contains("keyframe-snap"))
    }

    @Test func vfrFixtureAssessedRisky() throws {
        let file = Fixtures.generate(name: "h264-vfr.mp4", args: [
            "-f", "lavfi", "-i", "testsrc2=duration=10:size=320x180:rate=30",
            "-vf", "select='not(mod(n\\,3))+not(mod(n\\,7))'",
            "-fps_mode", "vfr",
            "-c:v", "libx264", "-pix_fmt", "yuv420p",
        ])
        let info = try probe.probe(file)
        let video = try #require(info.videoStreams.first)
        let assessment = try RiskDetector.assess(file: file, video: video, probe: probe)
        #expect(assessment.reasons.contains(.variableFrameRate))
    }
}
