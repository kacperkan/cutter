import Foundation

/// Renders ffmpeg invocations as copy-pasteable shell text (V5, V6).
public enum CommandText {
    /// Quick one-liner: keyframe-snap lossless cut (§C copy menu, V5).
    public static func snapOneLiner(
        input: URL, snappedStart: Double, end: Double, output: URL
    ) -> String {
        let args = SnapCut.arguments(
            input: input, start: snappedStart, end: end,
            output: output, policy: .standalone
        )
        return render(binary: "ffmpeg", arguments: args)
    }

    /// Exact multi-command smart-cut script (§C copy menu, V6).
    /// Rendered from the same plan the in-app executor runs.
    public static func smartScript(plan: SmartCutPlan) -> String {
        var lines: [String] = []
        for (index, step) in plan.steps.enumerated() {
            // The concat list file must exist before the concat step runs.
            if let list = plan.concatListContent,
               index == plan.steps.count - 1, plan.strategy == .splice {
                let listPath = step.arguments[step.arguments.firstIndex(of: "-i").map { $0 + 1 } ?? 0]
                lines.append("printf %s \(quote(list)) > \(quote(listPath))")
            }
            lines.append(render(binary: "ffmpeg", arguments: step.arguments))
        }
        return lines.joined(separator: "\n")
    }

    static func render(binary: String, arguments: [String]) -> String {
        ([binary] + arguments.map(quote)).joined(separator: " ")
    }

    /// POSIX single-quote escaping; leaves plain tokens untouched.
    static func quote(_ token: String) -> String {
        let safe = CharacterSet(charactersIn:
            "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-+:/=%")
        if token.unicodeScalars.allSatisfy({ safe.contains($0) }) && !token.isEmpty {
            return token
        }
        return "'" + token.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
