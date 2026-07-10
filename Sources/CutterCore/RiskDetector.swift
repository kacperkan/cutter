import Foundation

/// Why a source is too risky for smart-cut re-encode (V4, §R.8).
public enum RiskReason: Equatable, Sendable, CustomStringConvertible {
    case hdr(transfer: String)
    case wideGamut
    case tenBit
    case dolbyVision(profile: Int?)
    case variableFrameRate
    /// Splice produced decode errors at the seam (open-GOP CRA/RASL, §B.2).
    case spliceSeamUndecodable

    public var description: String {
        switch self {
        case .hdr(let transfer): return "HDR source (color_transfer=\(transfer))"
        case .wideGamut: return "wide-gamut source (color_primaries=bt2020)"
        case .tenBit: return ">8-bit source"
        case .dolbyVision(let profile):
            return "Dolby Vision source" + (profile.map { " (profile \($0))" } ?? "")
        case .variableFrameRate: return "variable frame rate source"
        case .spliceSeamUndecodable: return "splice seam failed decode verification (open-GOP source)"
        }
    }
}

public struct RiskAssessment: Equatable, Sendable {
    public let reasons: [RiskReason]
    public var isRisky: Bool { !reasons.isEmpty }

    public var warningText: String {
        "frame-exact cut unavailable: " + reasons.map(\.description).joined(separator: ", ")
            + " — falling back to keyframe-snap lossless cut"
    }
}

public struct RiskDetector {
    static let hdrTransfers: Set<String> = ["smpte2084", "arib-std-b67"]

    /// Metadata-only checks (§R.8): HDR transfer, bt2020 primaries, bit depth, DV.
    public static func staticReasons(video: VideoStreamInfo) -> [RiskReason] {
        var reasons: [RiskReason] = []
        if let transfer = video.colorTransfer, hdrTransfers.contains(transfer) {
            reasons.append(.hdr(transfer: transfer))
        } else if video.colorPrimaries == "bt2020" {
            reasons.append(.wideGamut)
        }
        // §R.8: bits_per_raw_sample may be 0/unset — check pix_fmt name too.
        let deepPixFmt = video.pixFmt.map { $0.contains("10") || $0.contains("12") } ?? false
        if (video.bitsPerRawSample ?? 0) > 8 || deepPixFmt {
            reasons.append(.tenBit)
        }
        if video.hasDolbyVision {
            reasons.append(.dolbyVision(profile: video.dolbyVisionProfile))
        }
        return reasons
    }

    /// V15: VFR verdict = rate-field mismatch AND packet-duration variance,
    /// both metadata-only. Guards against the 23.976fps false positive (§R.8).
    public static func rateFieldsMismatch(video: VideoStreamInfo) -> Bool {
        guard let r = video.rFrameRate?.doubleValue,
              let avg = video.avgFrameRate?.doubleValue, avg > 0 else { return false }
        return abs(r - avg) / avg > 0.0005
    }

    /// True when >5% of packet-to-packet pts deltas deviate >10% from the median.
    public static func packetDeltasVary(_ packetTimes: [Double]) -> Bool {
        guard packetTimes.count >= 10 else { return false }
        let deltas = zip(packetTimes.dropFirst(), packetTimes).map(-)
        let median = deltas.sorted()[deltas.count / 2]
        guard median > 0 else { return true }
        let outliers = deltas.filter { abs($0 - median) / median > 0.10 }
        return Double(outliers.count) / Double(deltas.count) > 0.05
    }

    /// Full assessment: static reasons + two-gate VFR check over a sample window.
    public static func assess(
        file: URL, video: VideoStreamInfo, probe: FFprobe, sampleWindow: Double = 10
    ) throws -> RiskAssessment {
        var reasons = staticReasons(video: video)
        if rateFieldsMismatch(video: video) {
            let times = try probe.videoPacketTimes(in: file, from: 0, to: sampleWindow)
            if packetDeltasVary(times) {
                reasons.append(.variableFrameRate)
            }
        }
        return RiskAssessment(reasons: reasons)
    }
}
