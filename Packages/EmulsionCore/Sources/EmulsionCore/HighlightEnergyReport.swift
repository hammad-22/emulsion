import Foundation

/// Where a photo's halation took the energy of its clipped highlights from (MOV-158), as shares of its clipped light
/// (the brightest channel of the clipped light, summed at most `HighlightEnergyMap.maxLongEdge` pixels long). For
/// debugging and review, not the preview path.
public struct HighlightEnergyReport: Sendable, Equatable {
    /// Clipped light the map measured and adds energy to.
    public let measured: Double
    /// Clipped light where the measurement saturated (a lower bound) and the measured source was still the larger.
    public let lowerBoundUsingMeasurement: Double
    /// Clipped light where the measurement saturated and the look's estimate gave the larger source.
    public let lowerBoundUsingEstimate: Double
    /// Clipped light the map adds nothing to: a light that moved between the frames, or one really at the clip.
    public let unmatched: Double
    /// Most stops over the clip the map adds to any clipped pixel.
    public let maxStops: Double

    public init(measured: Double, lowerBoundUsingMeasurement: Double, lowerBoundUsingEstimate: Double, unmatched: Double, maxStops: Double)
    {
        self.measured = measured
        self.lowerBoundUsingMeasurement = lowerBoundUsingMeasurement
        self.lowerBoundUsingEstimate = lowerBoundUsingEstimate
        self.unmatched = unmatched
        self.maxStops = maxStops
    }
}
