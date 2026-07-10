import Foundation

/// Per-channel waveform envelopes: peak (max-abs) and RMS per bucket, 0…1.
public struct WaveformData: Equatable, Sendable {
    public struct Channel: Equatable, Sendable {
        public let peaks: [Float]
        public let rms: [Float]

        public init(peaks: [Float], rms: [Float]) {
            self.peaks = peaks
            self.rms = rms
        }
    }

    public let channels: [Channel]

    public init(channels: [Channel]) {
        self.channels = channels
    }

    public var isEmpty: Bool { channels.isEmpty || channels[0].peaks.isEmpty }

    /// Slice covering [from, to) of a recording spanning `totalDuration`,
    /// downsampled (max-reduce) to at most `maxPoints` per channel — buckets
    /// are extracted densely once, the renderer asks for pixel density (§C).
    public func visibleSlice(
        from: Double, to: Double, totalDuration: Double, maxPoints: Int
    ) -> WaveformData {
        guard !isEmpty, totalDuration > 0, to > from, maxPoints > 1 else {
            return WaveformData(channels: [])
        }
        let bucketCount = channels[0].peaks.count
        let lo = max(0, Int(from / totalDuration * Double(bucketCount)))
        let hi = min(bucketCount, Int(to / totalDuration * Double(bucketCount)) + 1)
        guard hi - lo > 1 else { return WaveformData(channels: []) }

        func reduce(_ values: ArraySlice<Float>) -> [Float] {
            guard values.count > maxPoints else { return Array(values) }
            let stride = Double(values.count) / Double(maxPoints)
            var out: [Float] = []
            out.reserveCapacity(maxPoints)
            let base = values.startIndex
            for i in 0..<maxPoints {
                let start = base + Int(Double(i) * stride)
                let end = min(values.endIndex, max(start + 1, base + Int(Double(i + 1) * stride)))
                out.append(values[start..<end].max() ?? 0)
            }
            return out
        }

        return WaveformData(channels: channels.map {
            WaveformData.Channel(
                peaks: reduce($0.peaks[lo..<hi]),
                rms: reduce($0.rms[lo..<hi])
            )
        })
    }

    /// Scales all envelopes by the global max peak so the loudest point
    /// fills the strip while peak/RMS proportions stay truthful.
    public func displayNormalized() -> WaveformData {
        let maxPeak = channels.flatMap(\.peaks).max() ?? 0
        guard maxPeak > 0 else { return self }
        return WaveformData(channels: channels.map {
            Channel(peaks: $0.peaks.map { $0 / maxPeak }, rms: $0.rms.map { $0 / maxPeak })
        })
    }
}

/// Extracts audio waveform data for timeline display.
/// Decodes the first audio stream to low-rate PCM via ffmpeg (up to 2
/// channels, kept separate) and reduces to `buckets` peak+RMS envelopes.
public struct WaveformExtractor {
    static let sampleRate = 8000

    let tools: FFmpegTools
    let runner: any CommandRunning

    public init(tools: FFmpegTools, runner: any CommandRunning = ProcessRunner()) {
        self.tools = tools
        self.runner = runner
    }

    /// Empty result when the file has no audio stream.
    /// - Parameter channelCount: source channel count (from probe); capped at 2.
    public func waveform(in file: URL, buckets: Int, channelCount: Int) throws -> WaveformData {
        let channels = max(1, min(2, channelCount))
        let data: Data
        do {
            data = try decodePCM(file, channels: channels)
        } catch let error as CommandError
            where error.stderr.contains("does not contain any stream") {
            return WaveformData(channels: [])
        }
        return Self.reduce(pcm: data, buckets: buckets, channels: channels)
    }

    private func decodePCM(_ file: URL, channels: Int) throws -> Data {
        try runner.run(tools.ffmpeg, arguments: [
            "-v", "error",
            "-i", file.path,
            "-map", "a:0?",
            "-ac", String(channels),
            "-ar", String(Self.sampleRate),
            "-c:a", "pcm_s16le",
            "-f", "s16le",
            "-",
        ])
    }

    /// Buckets interleaved little-endian s16 samples into per-channel
    /// peak (max-abs) and RMS envelopes, 0…1.
    static func reduce(pcm data: Data, buckets: Int, channels: Int) -> WaveformData {
        let frameCount = data.count / (2 * channels)
        guard frameCount > 0, buckets > 0, channels > 0 else {
            return WaveformData(channels: [])
        }
        let framesPerBucket = max(1, frameCount / buckets)

        return data.withUnsafeBytes { raw -> WaveformData in
            let samples = raw.bindMemory(to: Int16.self)
            var result: [WaveformData.Channel] = []
            for channel in 0..<channels {
                var peaks: [Float] = []
                var rms: [Float] = []
                peaks.reserveCapacity(buckets)
                rms.reserveCapacity(buckets)
                var frame = 0
                while frame < frameCount && peaks.count < buckets {
                    let end = min(frame + framesPerBucket, frameCount)
                    var peak: Int32 = 0
                    var sumSquares = 0.0
                    for f in frame..<end {
                        let sample = Int32(samples[f * channels + channel].littleEndian)
                        peak = Swift.max(peak, Swift.abs(sample))
                        sumSquares += Double(sample) * Double(sample)
                    }
                    let count = Double(end - frame)
                    peaks.append(Swift.min(1, Float(peak) / Float(Int16.max)))
                    rms.append(Swift.min(1, Float((sumSquares / count).squareRoot() / Double(Int16.max))))
                    frame = end
                }
                result.append(WaveformData.Channel(peaks: peaks, rms: rms))
            }
            return WaveformData(channels: result)
        }
    }
}
