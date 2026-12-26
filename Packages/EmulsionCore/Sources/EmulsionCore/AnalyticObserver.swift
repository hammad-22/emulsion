import Foundation

/// CIE 1931 2° color-matching functions as Wyman, Sloan & Shirley's piecewise Gaussians (JCGT 2(2), 2013),
/// so no CIE table (CC BY-SA 4.0) is needed.
package enum AnalyticObserver {
    package static func xyz(nanometers lambda: Double) -> SIMD3<Double> {
        let x1 = (lambda - 442.0) * (lambda < 442.0 ? 0.0624 : 0.0374)
        let x2 = (lambda - 599.8) * (lambda < 599.8 ? 0.0264 : 0.0323)
        let x3 = (lambda - 501.1) * (lambda < 501.1 ? 0.0490 : 0.0382)
        let x = 0.362 * exp(-0.5 * x1 * x1) + 1.056 * exp(-0.5 * x2 * x2) - 0.065 * exp(-0.5 * x3 * x3)

        let y1 = (lambda - 568.8) * (lambda < 568.8 ? 0.0213 : 0.0247)
        let y2 = (lambda - 530.9) * (lambda < 530.9 ? 0.0613 : 0.0322)
        let y = 0.821 * exp(-0.5 * y1 * y1) + 0.286 * exp(-0.5 * y2 * y2)

        let z1 = (lambda - 437.0) * (lambda < 437.0 ? 0.0845 : 0.0278)
        let z2 = (lambda - 459.0) * (lambda < 459.0 ? 0.0385 : 0.0725)
        let z = 1.217 * exp(-0.5 * z1 * z1) + 0.681 * exp(-0.5 * z2 * z2)

        return SIMD3(max(0, x), max(0, y), max(0, z))
    }
}
