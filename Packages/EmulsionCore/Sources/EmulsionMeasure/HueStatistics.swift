import Foundation
import simd

/// HSV hue angles in degrees and their circular mean.
enum HueStatistics {
    /// Under this resultant length the hues point every way and have no mean direction.
    private static let minimumResultant = 0.1

    /// Hue in `[0, 360)`, or nil for an achromatic color.
    static func degrees(_ c: SIMD3<Double>) -> Double? {
        let maxC = c.max()
        let delta = maxC - c.min()
        guard delta > 1e-6 else { return nil }
        let sector =
            if maxC == c.x {
                (c.y - c.z) / delta
            } else if maxC == c.y {
                (c.z - c.x) / delta + 2
            } else {
                (c.x - c.y) / delta + 4
            }
        return sector < 0 ? 60 * sector + 360 : 60 * sector
    }

    /// The circular mean in `[0, 360)`, or nil when there is none.
    static func mean(_ degrees: [Double]) -> Double? {
        guard !degrees.isEmpty else { return nil }
        let sum = degrees.map { $0 * .pi / 180 }.reduce(SIMD2<Double>.zero) { $0 + SIMD2(cos($1), sin($1)) }
        guard simd_length(sum) / Double(degrees.count) > minimumResultant else { return nil }
        let mean = atan2(sum.y, sum.x) * 180 / .pi
        return mean < 0 ? mean + 360 : mean
    }

    /// `b − a` the short way around, in `[−180, 180]`.
    static func difference(from a: Double, to b: Double) -> Double { remainder(b - a, 360) }
}
