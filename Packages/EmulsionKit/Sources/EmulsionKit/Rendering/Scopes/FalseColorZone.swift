import Foundation

/// A band of displayed luminance, in stops from 18% gray, and the color false color paints it. The colors are a
/// convention (green for middle gray, red for white), not a measurement.
public struct FalseColorZone: Equatable, Sendable {
    /// Linear luminance of middle gray, where display white is 1.
    public static let middleGray = 0.18
    /// Display white is log2(1 / 0.18) = 2.47 stops above middle gray; red starts just below it.
    static let whiteStops = 2.45

    /// Where the band starts; nil for the darkest, which has no lower end.
    public let lowerStops: Double?
    public let label: String
    /// sRGB code values, 0 to 1.
    public let red, green, blue: Double

    /// Darkest first. A numbered band is centered on its stop: "0" is ±½ stop around middle gray.
    public static let all: [Self] = [
        Self(lowerStops: nil, label: "−6", red: 0.30, green: 0.08, blue: 0.42),
        Self(lowerStops: -5.5, label: "−5", red: 0.24, green: 0.20, blue: 0.75),
        Self(lowerStops: -4.5, label: "−4", red: 0.12, green: 0.42, blue: 0.92),
        Self(lowerStops: -3.5, label: "−3", red: 0.10, green: 0.66, blue: 0.80),
        Self(lowerStops: -2.5, label: "−2", red: 0.27, green: 0.36, blue: 0.40),
        Self(lowerStops: -1.5, label: "−1", red: 0.50, green: 0.50, blue: 0.50),
        Self(lowerStops: -0.5, label: "0", red: 0.25, green: 0.72, blue: 0.30),
        Self(lowerStops: 0.5, label: "+1", red: 0.96, green: 0.62, blue: 0.66),
        Self(lowerStops: 1.5, label: "+2", red: 0.98, green: 0.86, blue: 0.25),
        Self(lowerStops: whiteStops, label: String(localized: "White", bundle: .module), red: 0.93, green: 0.16, blue: 0.13),
    ]

    var lowerLuminance: Double? { lowerStops.map { Self.middleGray * exp2($0) } }
}
