import CoreImage
import EmulsionFixtures
import Foundation
import Testing
import simd

@testable import EmulsionCore

/// The output gamut fit (`fitP3` in Emulsion.ci.metal) against a reference that searches the P3 boundary for
/// every color, while the kernel skips the search where the fit changes nothing (MOV-173). A display-referred
/// photo at zero edits is its own values through the fit, so it shows the fit alone.
struct GamutFitTests {
    /// Chromas on both sides of the compression start (85% of the boundary), inside P3: 36 hues, OKLab lightness 0.2 to 0.95.
    /// Measured at worst: 0.10 codes (half-float negative included).
    @Test func fitMatchesABoundarySearchOnBothSidesOfItsLimit() throws {
        var inputs: [SIMD3<Double>] = []
        for hue in stride(from: 0.0, to: 360, by: 10) {
            for lightness in stride(from: 0.2, through: 0.95, by: 0.15) {
                let axis = SIMD2(cos(hue * .pi / 180), sin(hue * .pi / 180))
                let boundary = ReferenceFit.boundaryChroma(lightness, axis)
                for fraction in [0.4, 0.8, 0.845, 0.855, 0.9, 0.999] {
                    inputs.append(simd_clamp(ReferenceFit.linearP3(lightness, axis * boundary * fraction), .zero, .one))
                }
            }
        }
        let codes = inputs.map { p in SIMD3<Float>((0..<3).map { Float(Fixtures.encode(p[$0])) }) }
        let renderer = EmulsionTestCase.sharedRenderer
        let negative = try renderer.materialize(
            renderer.developer.sceneFromDisplay(Fixtures.row(codes, space: DisplayFixtures.displayP3)))
        let output = EmulsionTestCase.codes(try renderer.render(negative, .neutral))
        var worst = 0.0
        for (i, input) in inputs.enumerated() {
            let fitted = ReferenceFit.fit(input)
            for c in 0..<3 { worst = max(worst, abs(output[i][c] - 255 * Fixtures.encode(fitted[c]))) }
        }
        #expect(worst <= Self.toleranceCodes, "largest difference \(worst) codes")
    }

    static let toleranceCodes = 0.15
}

/// `fitP3` in double precision, always searching the boundary. Linear Display P3 in and out.
private enum ReferenceFit {
    static func fit(_ p3: SIMD3<Double>) -> SIMD3<Double> {
        let lms = lmsFromP3 * p3
        let lab = labFromRootLMS * SIMD3(cbrt(lms.x), cbrt(lms.y), cbrt(lms.z))
        let (lightness, ab) = (min(max(lab.x, 0), 1), SIMD2(lab.y, lab.z))
        let chroma = simd_length(ab)
        guard chroma >= 1e-6 else { return SIMD3(repeating: pow(lightness, 3)) }
        let boundary = boundaryChroma(lightness, ab / chroma)
        let distance = min(compress(chroma / max(boundary, 1e-6)), 1)
        return simd_clamp(linearP3(lightness, ab / chroma * boundary * distance), .zero, .one)
    }

    static func boundaryChroma(_ lightness: Double, _ axis: SIMD2<Double>) -> Double {
        var (low, high) = (0.0, 0.5)
        for _ in 0..<40 {
            let middle = (low + high) / 2
            let p = linearP3(lightness, axis * middle)
            if p.min() >= -1e-5 && p.max() <= 1.00001 { low = middle } else { high = middle }
        }
        return low
    }

    static func linearP3(_ lightness: Double, _ ab: SIMD2<Double>) -> SIMD3<Double> {
        let root = labFromRootLMS.inverse * SIMD3(lightness, ab.x, ab.y)
        return lmsFromP3.inverse * (root * root * root)
    }

    /// The Reference Gamut Compression curve with the kernel's threshold, limit and power.
    private static func compress(_ distance: Double) -> Double {
        let (start, limit, power) = (0.85, 1.35, 1.2)
        guard distance >= start else { return distance }
        let scale = (limit - start) / pow(pow((1 - start) / (limit - start), -power) - 1, 1 / power)
        let n = (distance - start) / scale
        return start + scale * n / pow(1 + pow(n, power), 1 / power)
    }

    /// Ottosson's OKLab matrices, from linear sRGB through the sRGB → Display P3 matrix (both D65).
    private static let lmsFromP3 =
        simd_double3x3(rows: [
            SIMD3(0.4122214708, 0.5363325363, 0.0514459929), SIMD3(0.2119034982, 0.6806995451, 0.1073969566),
            SIMD3(0.0883024619, 0.2817188376, 0.6299787005),
        ])
        * simd_double3x3(rows: [
            SIMD3(0.8224619687, 0.1775380313, 0), SIMD3(0.0331941989, 0.9668058011, 0),
            SIMD3(0.0170826307, 0.0723974407, 0.9105199286),
        ]).inverse
    private static let labFromRootLMS = simd_double3x3(rows: [
        SIMD3(0.2104542553, 0.7936177850, -0.0040720468), SIMD3(1.9779984951, -2.4285922050, 0.4505937099),
        SIMD3(0.0259040371, 0.7827717662, -0.8086757660),
    ])
}
