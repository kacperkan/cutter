import Testing
import Foundation
@testable import CutterCore

private func executables(at paths: Set<String>) -> (URL) -> Bool {
    { paths.contains($0.path) }
}

@Test func findsBothToolsOnPath() throws {
    let tools = try FFmpegLocator.locate(
        environment: ["PATH": "/fake/bin"],
        isExecutable: executables(at: ["/fake/bin/ffmpeg", "/fake/bin/ffprobe"])
    )
    #expect(tools.ffmpeg.path == "/fake/bin/ffmpeg")
    #expect(tools.ffprobe.path == "/fake/bin/ffprobe")
}

@Test func fallsBackToHomebrewWhenPathEmpty() throws {
    let tools = try FFmpegLocator.locate(
        environment: [:],  // launchd-like: no PATH
        isExecutable: executables(at: ["/opt/homebrew/bin/ffmpeg", "/opt/homebrew/bin/ffprobe"])
    )
    #expect(tools.ffmpeg.path == "/opt/homebrew/bin/ffmpeg")
}

@Test func intelHomebrewProbedAfterAppleSilicon() throws {
    let tools = try FFmpegLocator.locate(
        environment: [:],
        isExecutable: executables(at: ["/usr/local/bin/ffmpeg", "/usr/local/bin/ffprobe"])
    )
    #expect(tools.ffmpeg.path == "/usr/local/bin/ffmpeg")
}

@Test func ffmpegWithoutFfprobeIsNotEnough() {
    #expect(throws: FFmpegLocatorError.self) {
        try FFmpegLocator.locate(
            environment: ["PATH": "/fake/bin"],
            isExecutable: executables(at: ["/fake/bin/ffmpeg"])
        )
    }
}

@Test func missingToolsErrorMentionsBrewHint() {
    do {
        _ = try FFmpegLocator.locate(environment: [:], isExecutable: { _ in false })
        Issue.record("expected throw")
    } catch {
        let message = (error as? LocalizedError)?.errorDescription ?? ""
        #expect(message.contains("brew install ffmpeg"))
        #expect(message.contains("/opt/homebrew/bin"))
    }
}
