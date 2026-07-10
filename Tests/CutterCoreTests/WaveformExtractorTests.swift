import Testing
import Foundation
@testable import CutterCore

@Test func reduceBucketsPeaksAndRMS() {
    // mono: two loud samples then two quiet ones
    var samples: [Int16] = [16384, -16384, 100, -100]
    let data = samples.withUnsafeMutableBytes { Data($0) }
    let wave = WaveformExtractor.reduce(pcm: data, buckets: 2, channels: 1)
    let channel = wave.channels[0]
    #expect(channel.peaks.count == 2)
    #expect(abs(channel.peaks[0] - 0.5) < 0.01)
    #expect(channel.peaks[1] < 0.01)
    // constant-magnitude bucket: RMS == peak
    #expect(abs(channel.rms[0] - 0.5) < 0.01)
}

@Test func reduceSplitsChannels() {
    // interleaved stereo: L loud, R quiet
    var samples: [Int16] = [16384, 100, -16384, -100, 16384, 100, -16384, -100]
    let data = samples.withUnsafeMutableBytes { Data($0) }
    let wave = WaveformExtractor.reduce(pcm: data, buckets: 1, channels: 2)
    #expect(wave.channels.count == 2)
    #expect(abs(wave.channels[0].peaks[0] - 0.5) < 0.01)
    #expect(wave.channels[1].peaks[0] < 0.01)
}

@Test func reduceHandlesEmptyAndIntMin() {
    #expect(WaveformExtractor.reduce(pcm: Data(), buckets: 10, channels: 1).isEmpty)
    var samples: [Int16] = [Int16.min]
    let data = samples.withUnsafeMutableBytes { Data($0) }
    let wave = WaveformExtractor.reduce(pcm: data, buckets: 1, channels: 1)
    #expect(wave.channels[0].peaks == [1.0])  // clamped, not overflowed
}

@Test func displayNormalizationPreservesRMSRatio() {
    let channel = WaveformData.Channel(peaks: [0.5, 0.25], rms: [0.35, 0.2])
    let normalized = WaveformData(channels: [channel]).displayNormalized()
    #expect(normalized.channels[0].peaks == [1.0, 0.5])
    #expect(abs(normalized.channels[0].rms[0] - 0.7) < 0.001)
}

@Suite struct WaveformIntegrationTests {
    @Test func sineFixtureHasUniformPeaksAndSineRMS() throws {
        let extractor = WaveformExtractor(tools: Fixtures.tools)
        let wave = try extractor.waveform(in: Fixtures.h264TwoSecondGOP, buckets: 100, channelCount: 1)
        let channel = try #require(wave.channels.first)
        #expect(channel.peaks.count == 100)
        #expect(channel.peaks.allSatisfy { $0 > 0.05 })
        // pure sine: RMS ≈ peak / √2
        let midBucket = 50
        let ratio = channel.rms[midBucket] / channel.peaks[midBucket]
        #expect(abs(Double(ratio) - 1.0 / 2.0.squareRoot()) < 0.1)
    }

    @Test func stereoChannelsExtractedSeparately() throws {
        // L = loud sine, R = same sine at 10% volume
        let stereo = Fixtures.generate(name: "stereo-lr.mp4", args: [
            "-f", "lavfi", "-i", "testsrc2=duration=3:size=320x180:rate=24",
            "-f", "lavfi", "-i",
            "aevalsrc=sin(440*2*PI*t)|0.1*sin(440*2*PI*t):s=44100:d=3",
            "-c:v", "libx264", "-pix_fmt", "yuv420p",
            "-c:a", "aac", "-shortest",
        ])
        let extractor = WaveformExtractor(tools: Fixtures.tools)
        let wave = try extractor.waveform(in: stereo, buckets: 50, channelCount: 2)
        #expect(wave.channels.count == 2)
        let left = wave.channels[0].peaks.max() ?? 0
        let right = wave.channels[1].peaks.max() ?? 0
        #expect(left > right * 5, "expected loud L, quiet R — got L=\(left) R=\(right)")
    }

    @Test func videoWithoutAudioYieldsEmptyWaveform() throws {
        let silent = Fixtures.generate(name: "no-audio.mp4", args: [
            "-f", "lavfi", "-i", "testsrc2=duration=2:size=320x180:rate=24",
            "-c:v", "libx264", "-pix_fmt", "yuv420p",
        ])
        let extractor = WaveformExtractor(tools: Fixtures.tools)
        let wave = try extractor.waveform(in: silent, buckets: 100, channelCount: 1)
        #expect(wave.isEmpty)
    }
}
