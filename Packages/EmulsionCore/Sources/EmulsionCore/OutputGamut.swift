import simd

/// Swift mirror of the film kernels' output gamut fit, `fitP3` in `Emulsion.ci.metal`: OKLab chroma above 85% of
/// the Display P3 boundary is compressed toward it at constant lightness and hue, then clamped into P3; for a photo
/// (`fitPhotoP3`) from the photo's own chroma on, so its colors are kept. Its constants
/// and results must match the kernel, which skips the boundary search where the fit changes nothing (MOV-173);
/// `LookMatchingRenderTests` checks it against the GPU. `FilmModel.render` stops before this step.
package enum OutputGamut {
    /// The kernel's compression curve: starts at 85% of the boundary chroma, maps 1.35× onto it, with power 1.2
    /// (after the ACES Reference Gamut Compression's power curve; artistic constants).
    private static let compressionStart = 0.85
    private static let compressionLimit = 1.35
    private static let compressionPower = 1.2
    /// A start this close to the boundary leaves no room to compress in: chroma is held at the start.
    private static let fullCompressionStart = 0.9999
    /// The kernel's boundary search: 16 bisections of OKLab chroma over [0, 0.5], inside P3 within 1e-5.
    private static let boundarySteps = 16
    private static let maximumBoundaryChroma = 0.5
    private static let insideTolerance = 1e-5
    /// Below this OKLab chroma the color is treated as neutral; the boundary divisor's floor is the same 1e-6.
    private static let neutralChroma = 1e-6
    private static let minimumBoundaryChroma = 1e-6

    private static let linearSRGBFromLinearP3 = InputColorSpace.displayP3.toWorking
    private static let linearP3FromLinearSRGB = linearSRGBFromLinearP3.inverse

    /// OKLab of linear Display P3, as the kernels compute it (`toLab(fromP3(p))`).
    package static func oklab(fromLinearP3 rgb: SIMD3<Double>) -> SIMD3<Double> {
        OKLab.lab(fromSRGB: linearSRGBFromLinearP3 * rgb)
    }

    package static func linearP3(fromOKLab lab: SIMD3<Double>) -> SIMD3<Double> {
        linearP3FromLinearSRGB * OKLab.sRGB(fromLab: lab)
    }

    /// Linear Display P3 print output → the displayed linear Display P3, in [0, 1].
    package static func fitP3(_ linearP3: SIMD3<Double>) -> SIMD3<Double> { fitted(linearP3, start: compressionStart) }

    /// `fitP3` for the relative print of a photo that is `photo` without edits. `share` is how much of the photo's own
    /// start is kept: 1, or less under a light leak (the lowest channel of `FilmModel.photoShare`).
    static func fitPhotoP3(_ linearP3: SIMD3<Double>, photo: SIMD3<Double>, share: Double = 1) -> SIMD3<Double> {
        let lab = oklab(fromLinearP3: photo)
        let chroma = hypot(lab.y, lab.z)
        guard chroma >= neutralChroma else { return fitP3(linearP3) }
        let boundary = boundaryChroma(lightness: lab.x, hue: SIMD2(lab.y, lab.z) / chroma)
        let start = max(compressionStart, chroma / max(boundary, minimumBoundaryChroma))
        return fitted(linearP3, start: compressionStart + (start - compressionStart) * share)
    }

    private static func fitted(_ linearP3: SIMD3<Double>, start: Double) -> SIMD3<Double> {
        var lab = oklab(fromLinearP3: linearP3)
        lab.x = min(1, max(0, lab.x))
        let chroma = hypot(lab.y, lab.z)
        guard chroma >= neutralChroma else { return SIMD3(repeating: lab.x * lab.x * lab.x) }
        let hue = SIMD2(lab.y, lab.z) / chroma
        let boundary = boundaryChroma(lightness: lab.x, hue: hue)
        let fitted = compressDistance(chroma / max(boundary, minimumBoundaryChroma), start: start) * boundary
        return simd_clamp(Self.linearP3(fromOKLab: SIMD3(lab.x, fitted * hue.x, fitted * hue.y)), .zero, SIMD3(repeating: 1))
    }

    private static func boundaryChroma(lightness: Double, hue: SIMD2<Double>) -> Double {
        var (inside, outside) = (0.0, maximumBoundaryChroma)
        for _ in 0..<boundarySteps {
            let chroma = 0.5 * (inside + outside)
            if insideP3(linearP3(fromOKLab: SIMD3(lightness, chroma * hue.x, chroma * hue.y))) { inside = chroma } else { outside = chroma }
        }
        return inside
    }

    private static func insideP3(_ p3: SIMD3<Double>) -> Bool { p3.min() >= -insideTolerance && p3.max() <= 1 + insideTolerance }

    /// Identity below `start`, then a power curve that reaches 1 at `compressionLimit` and is held there.
    private static func compressDistance(_ distance: Double, start: Double) -> Double {
        guard distance >= start else { return distance }
        guard start < fullCompressionStart else { return start }
        let (limit, power) = (compressionLimit, compressionPower)
        let scale = (limit - start) / pow(pow((1 - start) / (limit - start), -power) - 1, 1 / power)
        let n = (distance - start) / scale
        return min(1, start + scale * n / pow(1 + pow(n, power), 1 / power))
    }
}
