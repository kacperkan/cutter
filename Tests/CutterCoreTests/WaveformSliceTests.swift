import Testing
import Foundation
@testable import CutterCore

private func rampWaveform(buckets: Int) -> WaveformData {
    let peaks = (0..<buckets).map { Float($0) / Float(buckets) }
    return WaveformData(channels: [
        WaveformData.Channel(peaks: peaks, rms: peaks.map { $0 / 2 })
    ])
}

@Test func sliceSelectsVisibleRange() {
    let wave = rampWaveform(buckets: 1000)  // 10s recording
    let slice = wave.visibleSlice(from: 5, to: 10, totalDuration: 10, maxPoints: 10_000)
    let peaks = slice.channels[0].peaks
    // second half of the ramp: values ≥ ~0.5
    #expect(peaks.count > 400)
    #expect(peaks.first! >= 0.49)
    #expect(peaks.last! > 0.99)
}

@Test func sliceDownsamplesWithMaxReduce() {
    let wave = rampWaveform(buckets: 10_000)
    let slice = wave.visibleSlice(from: 0, to: 10, totalDuration: 10, maxPoints: 100)
    let peaks = slice.channels[0].peaks
    #expect(peaks.count == 100)
    // max-reduce: last point carries the ramp maximum, order preserved
    #expect(peaks.last! > 0.99)
    #expect(peaks == peaks.sorted())
    // rms downsampled alongside
    #expect(slice.channels[0].rms.count == 100)
}

@Test func sliceHandlesDegenerateInputs() {
    let wave = rampWaveform(buckets: 100)
    #expect(wave.visibleSlice(from: 5, to: 5, totalDuration: 10, maxPoints: 10).isEmpty)
    #expect(wave.visibleSlice(from: 0, to: 10, totalDuration: 0, maxPoints: 10).isEmpty)
    #expect(WaveformData(channels: []).visibleSlice(from: 0, to: 1, totalDuration: 1, maxPoints: 10).isEmpty)
}
