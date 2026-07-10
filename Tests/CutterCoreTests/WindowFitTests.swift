import Testing
import CoreGraphics
@testable import CutterCore

@Test func windowFitScalesDownOversizeVideo() {
    // 4K video on a 1920×1080 screen must scale down to fit
    let size = WindowFit.contentSize(
        videoWidth: 3840, videoHeight: 2160, chromeHeight: 360,
        screen: CGSize(width: 1920, height: 1080)
    )
    #expect(size.width <= 1920 * 0.92 + 1)
    #expect(size.height <= 1080 * 0.92 + 1)
    // aspect of the video area (height minus chrome) stays 16:9
    let videoH = size.height - 360
    #expect(abs(size.width / videoH - 16.0 / 9.0) < 0.05)
}

@Test func windowFitNeverUpscalesSmallVideo() {
    // small video on a big screen keeps native size (+ chrome)
    let size = WindowFit.contentSize(
        videoWidth: 640, videoHeight: 360, chromeHeight: 360,
        screen: CGSize(width: 3000, height: 2000)
    )
    #expect(size.width == 640)
    #expect(abs(size.height - (360 + 360)) < 1e-9)
}

@Test func windowFitEnforcesMinWidthAndHandlesZero() {
    // ultra-narrow video floors at min width
    let narrow = WindowFit.contentSize(
        videoWidth: 100, videoHeight: 800, chromeHeight: 360,
        screen: CGSize(width: 1920, height: 1080)
    )
    #expect(narrow.width >= 640)
    // zero dims → safe default
    let zero = WindowFit.contentSize(
        videoWidth: 0, videoHeight: 0, chromeHeight: 360,
        screen: CGSize(width: 1920, height: 1080)
    )
    #expect(zero.width > 0 && zero.height > 0)
}
