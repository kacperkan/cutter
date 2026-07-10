import Foundation

/// Portable cutting plan (§CONTEXT: Plan, V24). Serialized to JSON so another
/// tool — or Cutter itself — can re-apply the same cuts. Version-tagged;
/// loading an unknown version throws rather than crashing.
public struct CutterPlan: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public struct PlanSegment: Codable, Equatable, Sendable {
        public let start: Double
        public let end: Double
        public let mode: String          // "smart" | "snap"
        public let output: String        // filename
        public let command: String       // ready-to-run ffmpeg one-liner

        public init(start: Double, end: Double, mode: String, output: String, command: String) {
            self.start = start
            self.end = end
            self.mode = mode
            self.output = output
            self.command = command
        }
    }

    public let version: Int
    public let source: String            // absolute path to the video
    public let duration: Double
    public let outputDirectory: String
    public let segments: [PlanSegment]

    public init(
        source: String, duration: Double, outputDirectory: String, segments: [PlanSegment]
    ) {
        self.version = Self.currentVersion
        self.source = source
        self.duration = duration
        self.outputDirectory = outputDirectory
        self.segments = segments
    }

    public enum LoadError: Error, LocalizedError, Equatable {
        case unsupportedVersion(Int)

        public var errorDescription: String? {
            switch self {
            case .unsupportedVersion(let v):
                return "plan version \(v) is not supported by this build"
            }
        }
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    public static func decode(_ data: Data) throws -> CutterPlan {
        let plan = try JSONDecoder().decode(CutterPlan.self, from: data)
        guard plan.version <= currentVersion else {
            throw LoadError.unsupportedVersion(plan.version)
        }
        return plan
    }
}
