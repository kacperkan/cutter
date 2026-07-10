import Foundation

/// Resolved ffmpeg + ffprobe binary locations.
public struct FFmpegTools: Equatable, Sendable {
    public let ffmpeg: URL
    public let ffprobe: URL

    public init(ffmpeg: URL, ffprobe: URL) {
        self.ffmpeg = ffmpeg
        self.ffprobe = ffprobe
    }
}

public enum FFmpegLocatorError: Error, LocalizedError, Equatable {
    case notFound(searched: [String])

    public var errorDescription: String? {
        switch self {
        case .notFound(let searched):
            return """
            ffmpeg/ffprobe not found. Searched: \(searched.joined(separator: ", ")).
            Install with: brew install ffmpeg
            """
        }
    }
}

/// Finds ffmpeg + ffprobe. A Finder-launched app gets launchd's minimal
/// environment (no shell PATH), so the Homebrew directories are probed
/// explicitly in addition to whatever PATH contains.
public struct FFmpegLocator {
    static let homebrewDirectories = [
        "/opt/homebrew/bin",   // Apple Silicon
        "/usr/local/bin",      // Intel
    ]

    /// - Parameters:
    ///   - environment: process environment (PATH is honored when present)
    ///   - isExecutable: file check, injectable for tests
    public static func locate(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        isExecutable: (URL) -> Bool = { FileManager.default.isExecutableFile(atPath: $0.path) }
    ) throws -> FFmpegTools {
        let pathDirectories = (environment["PATH"] ?? "").split(separator: ":").map(String.init)
        var searched: [String] = []
        for directory in pathDirectories + homebrewDirectories {
            guard !searched.contains(directory) else { continue }
            searched.append(directory)
            let ffmpeg = URL(fileURLWithPath: directory).appendingPathComponent("ffmpeg")
            let ffprobe = URL(fileURLWithPath: directory).appendingPathComponent("ffprobe")
            if isExecutable(ffmpeg) && isExecutable(ffprobe) {
                return FFmpegTools(ffmpeg: ffmpeg, ffprobe: ffprobe)
            }
        }
        throw FFmpegLocatorError.notFound(searched: searched)
    }
}
