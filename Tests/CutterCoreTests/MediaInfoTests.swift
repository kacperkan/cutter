import Testing
import Foundation
@testable import CutterCore

private let hdrProbeJSON = """
{
  "streams": [
    {
      "index": 0,
      "codec_type": "video",
      "codec_name": "hevc",
      "width": 3840,
      "height": 2160,
      "pix_fmt": "yuv420p10le",
      "bits_per_raw_sample": "10",
      "color_transfer": "smpte2084",
      "color_primaries": "bt2020",
      "r_frame_rate": "30000/1001",
      "avg_frame_rate": "30000/1001",
      "time_base": "1/600",
      "bit_rate": "45000000",
      "has_b_frames": 1,
      "side_data_list": [
        { "side_data_type": "DOVI configuration record", "dv_profile": 8 }
      ]
    },
    { "index": 1, "codec_type": "audio", "codec_name": "aac" },
    { "index": 2, "codec_type": "data", "codec_name": "mett" }
  ],
  "format": { "duration": "12.345" }
}
""".data(using: .utf8)!

@Test func parsesHDRDolbyVisionStream() throws {
    let info = try MediaInfo.parse(ffprobeJSON: hdrProbeJSON)
    let video = try #require(info.videoStreams.first)
    #expect(video.codecName == "hevc")
    #expect(video.pixFmt == "yuv420p10le")
    #expect(video.bitsPerRawSample == 10)
    #expect(video.colorTransfer == "smpte2084")
    #expect(video.hasDolbyVision)
    #expect(video.dolbyVisionProfile == 8)
    #expect(video.bitRate == 45_000_000)
    #expect(video.timeBase == Rational("1/600"))
    #expect(info.audioStreams.count == 1)
    #expect(info.otherStreamCount == 1)
    #expect(info.duration == 12.345)
}

@Test func rationalParsing() {
    #expect(Rational("24000/1001")?.doubleValue != nil)
    #expect(Rational("1/0")?.doubleValue == nil)
    #expect(Rational("garbage") == nil)
}

@Test func parseKeyframesFiltersKFlag() throws {
    let json = """
    { "packets": [
      { "pts_time": "0.000000", "flags": "K__" },
      { "pts_time": "0.041708", "flags": "___" },
      { "pts_time": "2.002000", "flags": "K__" }
    ]}
    """.data(using: .utf8)!
    let frames = try FFprobe.parseKeyframes(packetJSON: json)
    #expect(frames == [0.0, 2.002])
}
