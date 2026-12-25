import Foundation
import simd

@testable import EmulsionCore

/// CIEDE2000 on Display P3 output (`ColorMath.deltaE2000`; Sharma, Wu & Dalal 2005; docs/CONSTANTS.md).
enum ColorDifference {
    private static let displayP3 = InputColorSpace.displayP3
    private static let white = ColorMath.xyz(displayP3.primaries.white)
    private static let p3ToXYZ: simd_double3x3 = {
        let p = displayP3.primaries
        return ColorMath.rgbToXYZ(p.r, p.g, p.b, white: p.white)
    }()

    /// No chromatic adaptation: both images compared share the display's D65 white.
    static func lab(fromDisplayP3 encoded: SIMD3<Double>) -> SIMD3<Double> {
        ColorMath.cieLab(fromXYZ: xyz(fromDisplayP3: encoded), white: white)
    }

    static func xyz(fromDisplayP3 encoded: SIMD3<Double>) -> SIMD3<Double> {
        p3ToXYZ * SIMD3(decode(encoded.x), decode(encoded.y), decode(encoded.z))
    }

    static func deltaE2000(displayP3 a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double {
        deltaE2000(lab(fromDisplayP3: a), lab(fromDisplayP3: b))
    }

    private static func decode(_ v: Double) -> Double { ColorMath.decode(v, curve: displayP3.curve) }

    static func deltaE2000(_ lab1: SIMD3<Double>, _ lab2: SIMD3<Double>) -> Double { ColorMath.deltaE2000(lab1, lab2) }

    struct Summary: Codable, Equatable, Sendable {
        let mean: Double
        /// Nearest-rank percentiles, computed in integers.
        let p95: Double
        let p999: Double
        let max: Double
        let count: Int

        init(_ values: [Double]) {
            count = values.count
            guard !values.isEmpty else {
                (mean, p95, p999, max) = (0, 0, 0, 0)
                return
            }
            let sorted = values.sorted()
            mean = values.reduce(0, +) / Double(values.count)
            p95 = sorted[Self.nearestRank(perMille: 950, count: values.count) - 1]
            p999 = sorted[Self.nearestRank(perMille: 999, count: values.count) - 1]
            max = sorted[sorted.count - 1]
        }

        private static func nearestRank(perMille: Int, count: Int) -> Int { (perMille * count + 999) / 1000 }
    }
}
