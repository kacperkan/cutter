import CoreGraphics

/// Window sizing math for fitting the opened video (pure, testable).
public enum WindowFit {
    /// Content size to show a `videoWidth×videoHeight` video plus `chromeHeight`
    /// of controls, scaled down to fit `screen` (never scaled up).
    public static func contentSize(
        videoWidth: Double, videoHeight: Double, chromeHeight: Double, screen: CGSize
    ) -> CGSize {
        guard videoWidth > 0, videoHeight > 0 else {
            return CGSize(width: 900, height: 700)
        }
        let maxW = screen.width * 0.92
        let maxH = screen.height * 0.92 - chromeHeight
        let scale = min(1, min(maxW / videoWidth, maxH / videoHeight))
        return CGSize(
            width: max(640, videoWidth * scale),
            height: videoHeight * scale + chromeHeight
        )
    }
}
