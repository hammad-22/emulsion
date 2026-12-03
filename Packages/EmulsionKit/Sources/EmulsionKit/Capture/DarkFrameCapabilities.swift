import Foundation

/// What decides whether dark frames can be taken (MOV-158), for a debug screen. Exposure values are as read, not live.
public struct DarkFrameCapabilities: Equatable, Sendable {
    /// Bayer RAW beside the main RAW format.
    public let bayerRAWAvailable: Bool
    /// The photo output's limit in the configuration captures use (0: no brackets).
    public let maxBracketedPhotoCount: Int
    public let supportsCustomExposure: Bool
    public let minExposureSeconds: Double
    public let minISO: Double
    public let exposureSeconds: Double
    public let iso: Double
    /// The lens's f-number.
    public let lensAperture: Double
    public let zoomFactor: Double

    public func issue(for bracket: HighlightBracket) -> HighlightCaptureReport.Issue? {
        guard bracket.isOn else { return nil }
        if !bayerRAWAvailable { return .noBayerRAW }
        if zoomFactor != 1 { return .zoomed }
        switch bracket.mode {
        case .off: return nil
        case .bracket:
            if maxBracketedPhotoCount == 0 { return .bracketUnsupported }
            return bracket.requestedStops.count > maxBracketedPhotoCount ? .bracketTruncated : nil
        case .singleShots: return supportsCustomExposure ? nil : .customExposureUnsupported
        }
    }
}
