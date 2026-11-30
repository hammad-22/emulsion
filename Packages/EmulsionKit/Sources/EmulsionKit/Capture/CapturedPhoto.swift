import EmulsionCore
import Foundation

public struct CapturedPhoto: Sendable {
    public let data: Data
    public let fileExtension: String
    /// The main frame's Exif exposure; nil when the camera didn't report it.
    public let exposure: CapturedExposure?
    /// Darker RAW frames for measuring the main frame's clipped light (MOV-158), held in memory only, never stored.
    public let darkFrames: [CapturedDarkFrame]
    /// Nil when no dark frames were asked for.
    public let highlightReport: HighlightCaptureReport?

    init(
        data: Data, fileExtension: String, exposure: CapturedExposure? = nil, darkFrames: [CapturedDarkFrame] = [],
        highlightReport: HighlightCaptureReport? = nil
    ) {
        self.data = data
        self.fileExtension = fileExtension
        self.exposure = exposure
        self.darkFrames = darkFrames
        self.highlightReport = highlightReport
    }

    /// The dark frames as the engine measures them: stops from both frames' Exif, else the planned stops.
    var measurableDarkFrames: [DarkFrame] {
        darkFrames.map { frame in
            let stops = exposure.flatMap { frame.exposure.stops(darkerThan: $0) } ?? frame.plannedStops
            return DarkFrame(data: frame.data, exposureStops: stops)
        }
    }
}

/// A Bayer RAW frame taken darker than the main frame right after it (MOV-158).
public struct CapturedDarkFrame: Sendable {
    public let data: Data
    public let exposure: CapturedExposure
    public let plannedStops: Double
}
