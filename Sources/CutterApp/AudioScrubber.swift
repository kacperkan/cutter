import AVFoundation

/// Audio scrubbing (V19, §CONTEXT: Audio scrub).
///
/// A dedicated AVPlayer plays the audio at natural rate (1.0 → pitch intact)
/// from the cursor while the pointer moves; it seeks to follow the cursor and
/// pauses after `idleTimeout` of no motion (motion-gated). Deliberately simple
/// and audible — natural pitch, no synthesized time-stretch.
@MainActor
final class AudioScrubber {
    static let idleTimeout = 0.12
    static let resyncThreshold = 0.15   // re-seek when playback drifts from cursor

    private var player: AVPlayer?
    private var ready = false
    private var idleTask: Task<Void, Never>?

    func load(url: URL) async {
        await MainActor.run { self.end(); self.ready = false }
        let item = AVPlayerItem(url: url)
        let player = AVPlayer(playerItem: item)
        player.volume = 1
        // wait until the item can actually render, else early rate/seek is dropped
        while item.status != .readyToPlay && item.status != .failed {
            try? await Task.sleep(for: .milliseconds(30))
        }
        await MainActor.run {
            self.player = player
            self.ready = item.status == .readyToPlay
        }
    }

    /// UI motion tick — play from the cursor (natural rate), follow it, re-arm
    /// the idle timer that pauses on stop.
    func scrub(to time: Double) {
        guard ready, let player else { return }
        let target = CMTime(seconds: max(0, time), preferredTimescale: 600)

        if player.rate == 0 {
            player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
            player.play()
        } else {
            // Only ever seek FORWARD (player fell behind on a fast drag). Never
            // seek backward: at slow drag the rate-1 player runs ahead of the
            // cursor, and re-seeking back replays audio = echo/doubling (B10).
            let behind = time - player.currentTime().seconds
            if behind > Self.resyncThreshold {
                player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
            }
        }
        armIdle()
    }

    /// Drag ended — pause immediately.
    func end() {
        idleTask?.cancel()
        idleTask = nil
        player?.pause()
    }

    private func armIdle() {
        idleTask?.cancel()
        idleTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.idleTimeout))
            guard !Task.isCancelled else { return }
            self?.player?.pause()
        }
    }
}
