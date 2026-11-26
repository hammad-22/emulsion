import CoreImage
import EmulsionFixtures
import Foundation
import simd

@testable import EmulsionCore

/// Statistics and flat-patch fixtures for the grain tests (`PrintGrainTests`).
enum GrainMeasurement {
    static func mean(_ v: [Double]) -> Double { v.reduce(0, +) / Double(v.count) }

    static func correlation(_ x: [Double], _ y: [Double]) -> Double {
        let (mx, my) = (mean(x), mean(y))
        var (sxy, sxx, syy) = (0.0, 0.0, 0.0)
        for (a, b) in zip(x, y) {
            sxy += (a - mx) * (b - my)
            sxx += (a - mx) * (a - mx)
            syy += (b - my) * (b - my)
        }
        return sxy / (sxx * syy).squareRoot()
    }

    /// P3 encoding (the sRGB transfer function) of display-linear values, ×255.
    static func codes(_ linear: SIMD3<Double>) -> SIMD3<Double> {
        SIMD3(Fixtures.encode(linear.x), Fixtures.encode(linear.y), Fixtures.encode(linear.z)) * 255
    }

    // MARK: Renders

    /// A uniform neutral scene `stops` from mid-gray.
    static func flat(stops: Double, width: Int, height: Int) -> CIImage {
        SceneFixtures.flat(0.18 * pow(2, stops), width: width, height: height)
    }

    /// Display-linear P3 values of the `size`×`size` square at (`x`, `y`) in `image`.
    static func linearCrop(_ image: CIImage, x: Int = 0, y: Int = 0, size: Int) -> [SIMD3<Double>] {
        Fixtures.encodedFloats(image.cropped(to: CGRect(x: x, y: y, width: size, height: size)), space: SceneFixtures.linearP3)
    }

    /// Display luma of each value, in codes.
    static func lumaCodes(_ linear: [SIMD3<Double>]) -> [Double] { linear.map { EmulsionTestCase.luma(codes($0)) } }

}
