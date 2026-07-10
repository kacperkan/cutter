import Foundation

public enum TimeParseError: Error, LocalizedError, Equatable {
    case badTime(String)
    case badSegment(String)

    public var errorDescription: String? {
        switch self {
        case .badTime(let s): return "cannot parse time '\(s)' — use seconds or HH:MM:SS.mmm"
        case .badSegment(let s): return "cannot parse segment '\(s)' — use START-END, e.g. 1:23.5-2:34 or 83.5-154"
        }
    }
}

/// Parses "83.5", "1:23.5", or "01:02:03.450" into seconds.
public func parseTime(_ string: String) throws -> Double {
    let parts = string.split(separator: ":").map(String.init)
    guard (1...3).contains(parts.count) else { throw TimeParseError.badTime(string) }
    var seconds = 0.0
    for part in parts {
        guard let value = Double(part), value >= 0 else { throw TimeParseError.badTime(string) }
        seconds = seconds * 60 + value
    }
    return seconds
}

/// Parses "A-B" into a Segment. Times may contain ':' but not '-'.
public func parseSegment(_ string: String) throws -> Segment {
    let parts = string.split(separator: "-").map(String.init)
    guard parts.count == 2 else { throw TimeParseError.badSegment(string) }
    return Segment(start: try parseTime(parts[0]), end: try parseTime(parts[1]))
}

/// Output name for segment N of an input: "<stem>-seg01.mp4".
public func segmentOutputURL(input: URL, index: Int, outputDirectory: URL?) -> URL {
    let directory = outputDirectory ?? defaultOutputDirectory(for: input)
    let stem = input.deletingPathExtension().lastPathComponent
    let ext = input.pathExtension.isEmpty ? "mp4" : input.pathExtension
    return directory.appendingPathComponent(
        String(format: "%@-seg%02d.%@", stem, index + 1, ext)
    )
}

/// Default segment directory (V23): a folder beside the video named after it.
public func defaultOutputDirectory(for input: URL) -> URL {
    let stem = input.deletingPathExtension().lastPathComponent
    return input.deletingLastPathComponent().appendingPathComponent(stem)
}
