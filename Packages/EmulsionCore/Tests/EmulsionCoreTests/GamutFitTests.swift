import CoreImage
import EmulsionFixtures
import Foundation
import Testing
import simd

@testable import EmulsionCore

/// The output gamut fit (`fitP3` and `fitPhotoP3` in Emulsion.ci.metal) against a reference that searches the P3 boundary
/// for every color, while the kernel skips the search where the fit changes nothing (MOV-173).
struct GamutFitTests {
    private let model = FilmLook.stock

    /// Prints of scene light on both sides of the compression start, through the film's Swift mirror and the reference.
    /// Measured: 0.03 codes at worst.
    @Test func printsOfSceneLightMatchABoundarySearch() throws {
        var edit = Adjustments.neutral
        edit.color = 0.6
        let scenes = Self.colors(fractions: [0.5, 0.8, 0.9, 0.999]).map { $0 * 0.5 }
        let prints = scenes.map { model.render($0, saturation: edit.printSaturation) }
        let distances = prints.map(ReferenceFit.boundaryFraction)
        #expect(distances.filter { $0 < 0.85 }.count > 100 && distances.filter { $0 > 0.85 }.count > 100)
        let image = Fixtures.row(scenes.map { SIMD3<Float>($0) }, space: SceneFixtures.linearP3)
        let output = EmulsionTestCase.codes(try EmulsionTestCase.render(image, edit))
        expectCodes(output, prints.map { ReferenceFit.fit($0) }, within: 0.15)
    }

    /// Edited photos, their colors on both sides of the compression start: the kernel, the reference and the engine's
    /// Swift mirror agree on where each photo color's own start is (MOV-132).
    /// Measured: 0.35 codes at worst.
    @Test(arguments: [(0.0, 0.0), (1, 0), (-1, 0), (0, 0.6), (0, -0.5)])
    func editedPhotosMatchABoundarySearch(exposure: Double, color: Double) throws {
        var edit = Adjustments.neutral
        (edit.exposure, edit.color) = (exposure, color)
        let photos = Self.colors(fractions: [0.4, 0.8, 0.845, 0.855, 0.9, 0.999])
        let output = EmulsionTestCase.codes(try EmulsionTestCase.sharedRenderer.render(try developed(photos), edit))
        let prints = photos.map { photo in
            let estimate = model.sceneEstimate(fromDisplay: photo)
            return model.renderRelative(
                estimate: estimate, edited: estimate * pow(2, exposure), lights: .zero, saturation: edit.printSaturation)
        }
        let fitted = zip(prints, photos).map { ReferenceFit.fit($0, photo: $1) }
        expectCodes(output, fitted, within: 0.5)
        for (i, reference) in fitted.enumerated() {
            let mirror = OutputGamut.fitPhotoP3(prints[i], photo: photos[i])
            #expect(simd_abs(mirror - reference).max() < 2e-4, "\(photos[i]): \(mirror) vs \(reference)")
        }
    }

    /// The nearer a photo color is to the boundary, the nearer its edited print is, when edits push them past it.
    @Test(arguments: [(0.5, 0.0), (-1, 0), (0, 0.6)])
    func editsKeepSaturationInOrder(exposure: Double, color: Double) throws {
        var edit = Adjustments.neutral
        (edit.exposure, edit.color) = (exposure, color)
        let fractions = (0...50).map { 0.75 + 0.25 * Double($0) / 50 }
        for hue in stride(from: 0.0, to: 360, by: 30) {
            let axis = SIMD2(cos(hue * .pi / 180), sin(hue * .pi / 180))
            let boundary = ReferenceFit.boundaryChroma(0.6, axis)
            let photos = fractions.map { simd_clamp(ReferenceFit.linearP3(0.6, axis * boundary * $0), .zero, .one) }
            let shown = Fixtures.encodedFloats(
                try EmulsionTestCase.sharedRenderer.render(try developed(photos), edit), space: SceneFixtures.linearP3)
            let saturation = shown.map(ReferenceFit.boundaryFraction)
            #expect(zip(saturation, saturation.dropFirst()).allSatisfy { $1 >= $0 - 1e-3 }, "hue \(hue): \(saturation)")
        }
    }

    /// 36 hues, OKLab lightness 0.2 to 0.95, at these fractions of the boundary chroma. Linear Display P3.
    static func colors(fractions: [Double]) -> [SIMD3<Double>] {
        stride(from: 0.0, to: 360, by: 10).flatMap { hue in
            stride(from: 0.2, through: 0.95, by: 0.15).flatMap { lightness in
                let axis = SIMD2(cos(hue * .pi / 180), sin(hue * .pi / 180))
                let boundary = ReferenceFit.boundaryChroma(lightness, axis)
                return fractions.map { simd_clamp(ReferenceFit.linearP3(lightness, axis * boundary * $0), .zero, .one) }
            }
        }
    }

    private func developed(_ photos: [SIMD3<Double>]) throws -> Negative {
        let picture = Fixtures.row(photos.map { SIMD3<Float>($0) }, space: SceneFixtures.linearP3)
        return try EmulsionTestCase.sharedRenderer.developer.sceneFromDisplay(picture)
    }

    private func expectCodes(
        _ output: [SIMD3<Double>], _ reference: [SIMD3<Double>], within tolerance: Double, sourceLocation: SourceLocation = #_sourceLocation
    ) {
        var worst = 0.0
        for (code, linear) in zip(output, reference) {
            for c in 0..<3 { worst = max(worst, abs(code[c] - 255 * Fixtures.encode(linear[c]))) }
        }
        print(String(format: "GAMUT FIT worst %.3f codes", worst))
        #expect(worst <= tolerance, "largest difference \(worst) codes", sourceLocation: sourceLocation)
    }
}

/// `fitP3`, and with a photo `fitPhotoP3`, in double precision, always searching the boundary. Linear Display P3 in and out.
enum ReferenceFit {
    static func fit(_ p3: SIMD3<Double>, photo: SIMD3<Double>? = nil) -> SIMD3<Double> {
        let lab = oklab(p3)
        let (lightness, ab) = (min(max(lab.x, 0), 1), SIMD2(lab.y, lab.z))
        let chroma = simd_length(ab)
        guard chroma >= 1e-6 else { return SIMD3(repeating: pow(lightness, 3)) }
        let boundary = boundaryChroma(lightness, ab / chroma)
        let start = max(0.85, photo.map(boundaryFraction) ?? 0)
        let distance = min(compress(chroma / max(boundary, 1e-6), from: start), max(start, 1))
        return simd_clamp(linearP3(lightness, ab / chroma * boundary * distance), .zero, .one)
    }

    /// A color's OKLab chroma over the boundary's at its lightness and hue.
    static func boundaryFraction(_ p3: SIMD3<Double>) -> Double {
        let lab = oklab(p3)
        let chroma = hypot(lab.y, lab.z)
        guard chroma >= 1e-6 else { return 0 }
        return chroma / max(boundaryChroma(min(max(lab.x, 0), 1), SIMD2(lab.y, lab.z) / chroma), 1e-6)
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

    private static func oklab(_ p3: SIMD3<Double>) -> SIMD3<Double> {
        let lms = lmsFromP3 * p3
        return labFromRootLMS * SIMD3(cbrt(lms.x), cbrt(lms.y), cbrt(lms.z))
    }

    static func linearP3(_ lightness: Double, _ ab: SIMD2<Double>) -> SIMD3<Double> {
        let root = labFromRootLMS.inverse * SIMD3(lightness, ab.x, ab.y)
        return lmsFromP3.inverse * (root * root * root)
    }

    /// The Reference Gamut Compression curve with the kernel's limit and power, starting at `start`.
    private static func compress(_ distance: Double, from start: Double) -> Double {
        let (limit, power) = (1.35, 1.2)
        guard distance >= start else { return distance }
        guard start < 1 else { return start }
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
