import Foundation

/// A rational number as ffprobe prints it, e.g. "24000/1001" or "1/12800".
public struct Rational: Equatable, Sendable {
    public let numerator: Int
    public let denominator: Int

    public init?(_ string: String) {
        let parts = string.split(separator: "/")
        guard parts.count == 2,
              let num = Int(parts[0]), let den = Int(parts[1]) else { return nil }
        numerator = num
        denominator = den
    }

    public var doubleValue: Double? {
        denominator == 0 ? nil : Double(numerator) / Double(denominator)
    }
}

public struct VideoStreamInfo: Equatable, Sendable {
    public let index: Int
    public let codecName: String
    public let width: Int
    public let height: Int
    public let pixFmt: String?
    public let bitsPerRawSample: Int?
    public let colorTransfer: String?
    public let colorPrimaries: String?
    public let rFrameRate: Rational?
    public let avgFrameRate: Rational?
    public let timeBase: Rational?
    public let bitRate: Int?
    public let level: Int?
    public let hasBFrames: Int
    public let hasDolbyVision: Bool
    public let dolbyVisionProfile: Int?
    public let startTime: Double?
}

public struct AudioStreamInfo: Equatable, Sendable {
    public let index: Int
    public let codecName: String
    public let startTime: Double?
    public let channels: Int
}

public struct MediaInfo: Equatable, Sendable {
    public let duration: Double
    /// Container-level bit rate — bitrate fallback when the stream lacks one (§R.2).
    public let formatBitRate: Int?
    public let videoStreams: [VideoStreamInfo]
    public let audioStreams: [AudioStreamInfo]

    /// Streams that are neither audio nor video (data, subtitles, attachments).
    public let otherStreamCount: Int
}

// MARK: - ffprobe JSON decoding

struct FFprobeOutput: Decodable {
    struct Format: Decodable {
        let duration: String?
        let bitRate: String?

        enum CodingKeys: String, CodingKey {
            case duration
            case bitRate = "bit_rate"
        }
    }

    struct SideData: Decodable {
        let sideDataType: String?
        let dvProfile: Int?

        enum CodingKeys: String, CodingKey {
            case sideDataType = "side_data_type"
            case dvProfile = "dv_profile"
        }
    }

    struct Stream: Decodable {
        let index: Int
        let codecType: String?
        let codecName: String?
        let width: Int?
        let height: Int?
        let pixFmt: String?
        let bitsPerRawSample: String?
        let colorTransfer: String?
        let colorPrimaries: String?
        let rFrameRate: String?
        let avgFrameRate: String?
        let timeBase: String?
        let bitRate: String?
        let level: Int?
        let hasBFrames: Int?
        let startTime: String?
        let channels: Int?
        let sideDataList: [SideData]?

        enum CodingKeys: String, CodingKey {
            case index
            case codecType = "codec_type"
            case codecName = "codec_name"
            case width, height
            case pixFmt = "pix_fmt"
            case bitsPerRawSample = "bits_per_raw_sample"
            case colorTransfer = "color_transfer"
            case colorPrimaries = "color_primaries"
            case rFrameRate = "r_frame_rate"
            case avgFrameRate = "avg_frame_rate"
            case timeBase = "time_base"
            case bitRate = "bit_rate"
            case level
            case hasBFrames = "has_b_frames"
            case startTime = "start_time"
            case channels
            case sideDataList = "side_data_list"
        }
    }

    let format: Format?
    let streams: [Stream]?
}

extension MediaInfo {
    static func parse(ffprobeJSON data: Data) throws -> MediaInfo {
        let decoded = try JSONDecoder().decode(FFprobeOutput.self, from: data)
        var videos: [VideoStreamInfo] = []
        var audios: [AudioStreamInfo] = []
        var others = 0

        for stream in decoded.streams ?? [] {
            switch stream.codecType {
            case "video":
                let dovi = stream.sideDataList?.first {
                    $0.sideDataType?.localizedCaseInsensitiveContains("DOVI") == true
                }
                videos.append(VideoStreamInfo(
                    index: stream.index,
                    codecName: stream.codecName ?? "unknown",
                    width: stream.width ?? 0,
                    height: stream.height ?? 0,
                    pixFmt: stream.pixFmt,
                    bitsPerRawSample: stream.bitsPerRawSample.flatMap(Int.init),
                    colorTransfer: stream.colorTransfer,
                    colorPrimaries: stream.colorPrimaries,
                    rFrameRate: stream.rFrameRate.flatMap(Rational.init),
                    avgFrameRate: stream.avgFrameRate.flatMap(Rational.init),
                    timeBase: stream.timeBase.flatMap(Rational.init),
                    bitRate: stream.bitRate.flatMap(Int.init),
                    level: stream.level,
                    hasBFrames: stream.hasBFrames ?? 0,
                    hasDolbyVision: dovi != nil,
                    dolbyVisionProfile: dovi?.dvProfile,
                    startTime: stream.startTime.flatMap(Double.init)
                ))
            case "audio":
                audios.append(AudioStreamInfo(
                    index: stream.index,
                    codecName: stream.codecName ?? "unknown",
                    startTime: stream.startTime.flatMap(Double.init),
                    channels: stream.channels ?? 1
                ))
            default:
                others += 1
            }
        }

        return MediaInfo(
            duration: decoded.format?.duration.flatMap(Double.init) ?? 0,
            formatBitRate: decoded.format?.bitRate.flatMap(Int.init),
            videoStreams: videos,
            audioStreams: audios,
            otherStreamCount: others
        )
    }
}
