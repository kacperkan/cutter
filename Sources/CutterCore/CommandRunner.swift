import Foundation

/// Runs an external tool and returns its stdout. Injectable for tests.
public protocol CommandRunning: Sendable {
    func run(_ tool: URL, arguments: [String]) throws -> Data
    /// Like `run`, but also returns stderr on success — ffmpeg exits 0 while
    /// still printing decode errors (§B.2), so exit status alone can't verify.
    func runCapturingStderr(_ tool: URL, arguments: [String]) throws -> (stdout: Data, stderr: String)
}

public extension CommandRunning {
    func runCapturingStderr(_ tool: URL, arguments: [String]) throws -> (stdout: Data, stderr: String) {
        (try run(tool, arguments: arguments), "")
    }
}

public struct CommandError: Error, LocalizedError {
    public let tool: String
    public let exitCode: Int32
    public let stderr: String

    public var errorDescription: String? {
        "\(tool) exited \(exitCode): \(stderr)"
    }
}

public struct ProcessRunner: CommandRunning {
    public init() {}

    public func run(_ tool: URL, arguments: [String]) throws -> Data {
        try runCapturingStderr(tool, arguments: arguments).stdout
    }

    public func runCapturingStderr(
        _ tool: URL, arguments: [String]
    ) throws -> (stdout: Data, stderr: String) {
        let process = Process()
        process.executableURL = tool
        process.arguments = arguments
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        // Never inherit the tty: ffmpeg reads stdin for interactive commands
        // and gets suspended by SIGTTIN when backgrounded (§B.5).
        process.standardInput = FileHandle.nullDevice
        try process.run()
        let outData = stdout.fileHandleForReading.readDataToEndOfFile()
        let errData = stderr.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let errText = String(data: errData, encoding: .utf8) ?? ""
        guard process.terminationStatus == 0 else {
            throw CommandError(
                tool: tool.lastPathComponent,
                exitCode: process.terminationStatus,
                stderr: errText
            )
        }
        return (outData, errText)
    }
}
