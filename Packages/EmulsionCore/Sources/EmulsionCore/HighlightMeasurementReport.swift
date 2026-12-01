import Foundation

/// How a highlight energy map was measured, for a debug screen (MOV-158). Shares are of the main frame's clipped light
/// (w·max channel, at the measurement size) and sum to 1 when it has any.
public struct HighlightMeasurementReport: Codable, Sendable, Equatable {
    public enum GainMapFormat: String, Codable, Sendable { case iso, apple }

    public struct DarkFrameResult: Codable, Sendable, Equatable {
        /// Stops darker than the main frame from Exif, and as cross-calibrated against the frame one step lighter.
        public let nominalStops: Double
        public let calibratedStops: Double
        /// Pixels the calibration used; under `HighlightMeasurer.minimumCalibrationPixels` the nominal stops are kept.
        public let calibrationPixels: Int
        /// The shift applied to register the frame to the main one, in main-frame pixels at full size (x right, y up).
        public let registrationShiftX: Double
        public let registrationShiftY: Double
        /// False when Vision found no shift, or one that lines the frames' light up worse than none, and the frame was used
        /// unshifted.
        public let isRegistered: Bool

        public var calibrationErrorStops: Double { calibratedStops - nominalStops }
    }

    public let source: HighlightEnergyMap.Source
    /// Stops over the clip the measurement could reach: the darkest frame's calibrated stops, or the gain map's headroom.
    public let ceilingStops: Double
    public let darkFrames: [DarkFrameResult]
    /// Clipped light measured in place.
    public let measuredShare: Double
    /// Clipped light matched to a light that moved, by the local search.
    public let matchedShare: Double
    /// Clipped light only bounded from below, because the measurement saturated too.
    public let lowerBoundShare: Double
    /// Clipped light with no counterpart, which follows `unmatchedPolicy`.
    public let unmatchedShare: Double
    /// Nil for a gain map, where the measurement is the same frame.
    public let unmatchedPolicy: UnmatchedPolicy?
    public let gainMapHeadroomStops: Double?
    public let gainMapFormat: GainMapFormat?
    public let measurementWidth: Int
    public let measurementHeight: Int
    /// The map's size as `HighlightEnergyMap.encoded()` writes it.
    public let mapBytes: Int
    public let buildMilliseconds: Double
}
