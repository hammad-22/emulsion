import CoreImage
import Foundation
import simd

/// Grain (MOV-30, `docs/FILM-THEORY.md` §6.2): a random fluctuation of the negative's dye density,
/// per layer, printed through the film. Each layer's density gets σ·n, with n white unit-variance
/// noise per pixel (kernel `grainNoise`) and σ the datasheet's granularity at that layer's exposure,
/// scaled from the datasheet's aperture to the pixel by Selwyn's law. The print's own granularity
/// is not modelled. The kernels `filmSystem` and `filmSystemRelative` mirror this; names match.
enum Grain {
    /// Table knots: a layer's log10 exposure relative to mid-gray (18% gray at camera stop 0; one
    /// stop is log10 2). The engine's density frame is generic (G-1), so σ is indexed by exposure.
    static let logExposureKnots = [-2.4, -2.01, -1.7, -1.27, -0.15, 0.38, 0.91, 2.4]
    /// Diffuse rms granularity σ_D at the datasheet's 48 µm aperture, at each knot. Source: Kodak
    /// H-1-5207 (rev. 3-26) granularity chart, digitized and read by density (chart x = 2.557 +
    /// 0.86·log exposure) in `Tools/grain-reference/granularity` (`engine_table`, minimax values;
    /// piecewise-linear error ≤ 5.2% against the trace). Held at the end values outside the knots.
    static let sigmaD48Red = [0.00531, 0.0051, 0.00689, 0.01035, 0.00609, 0.00585, 0.00528, 0.00448]
    static let sigmaD48Green = [0.00565, 0.00516, 0.00732, 0.01063, 0.00622, 0.00612, 0.00703, 0.00535]
    static let sigmaD48Blue = [0.01169, 0.012, 0.01617, 0.01612, 0.01185, 0.0142, 0.01261, 0.0084]
    /// The datasheet's microdensitometer aperture: "a 48-micrometre aperture" (circular).
    static let datasheetApertureDiameterMicrometres = 48.0
    /// Long edge of the 48 MP frames the clump size was look-reviewed on (iPhone ProRAW, 8064 × 6048).
    static let clumpReferenceLongEdge = 8064.0
    /// Clump σ per unit of size, film µm: s² pixels of correlation area at the reference frame (artistic).
    static let clumpSigmaMicrometresPerSize = FilmLook.micrometresPerPixel(longEdge: clumpReferenceLongEdge) / (4 * Double.pi).squareRoot()
    /// Below this clump σ (pixels) a neighbour's tap weight is under exp(−8), so the blur is skipped.
    static let minimumClumpSigmaPixels = 0.25

    /// σ_D at 48 µm per layer (red, green, blue) for each layer's log10 exposure: the kernel's
    /// `densitySigma` before the per-pixel scale, a sum over the seven segments.
    static func sigmaD48(logExposure: SIMD3<Double>) -> SIMD3<Double> {
        let rows = knotValues
        var sigma = rows[0]
        for i in 0..<(logExposureKnots.count - 1) {
            let t = (logExposure - logExposureKnots[i]) / (logExposureKnots[i + 1] - logExposureKnots[i])
            sigma += (rows[i + 1] - rows[i]) * simd_clamp(t, .zero, .one)
        }
        return sigma
    }

    /// σ(pixel) / σ(48 µm) by Selwyn's law, σ√area constant: √(π·24²) / p for a square pixel of side
    /// p µm. An approximation that assumes the aperture is much larger than the grain; for 0.5 µm
    /// grains the Boolean-model reference finds it within 4.1% for p ≥ 6.2 µm and 7–10% high at 3.1 µm.
    static func selwynScale(pixelPitchMicrometres p: Double) -> Double {
        (Double.pi).squareRoot() * datasheetApertureDiameterMicrometres / 2 / p
    }

    /// Density σ per pixel and layer before the clump blur (kernel `densitySigma`); see docs/FILM-THEORY.md §6.2.
    /// With a structure, σ is read at its tone knots and weighted there, as the kernel's table is.
    static func densitySigma(
        logExposure: SIMD3<Double>, amount: Double, size: Double, longEdge: Double, structure: GrainStructure? = nil
    ) -> SIMD3<Double> {
        let s = scale(amount: amount, size: size, longEdge: longEdge)
        guard let structure else { return sigmaD48(logExposure: logExposure) * s }
        return interpolated(table(structure).map { $0.sigma }, at: logExposure, knots: structure.toneLogExposure) * s
    }

    /// Density added to the negative layers for `noise` (kernel `grainDensity`).
    static func density(
        logExposure: SIMD3<Double>, noise: SIMD3<Double>, amount: Double, size: Double, color: Double, longEdge: Double,
        structure: GrainStructure? = nil
    ) -> SIMD3<Double> {
        let sigma = densitySigma(logExposure: logExposure, amount: amount, size: size, longEdge: longEdge, structure: structure)
        return FilmModel.saturated(sigma * noise, color)
    }

    /// The clump blur's σ in pixels for `size` on an image with this long edge.
    static func clumpSigmaPixels(size: Double, longEdge: Double) -> Double {
        size * clumpSigmaMicrometresPerSize / FilmLook.micrometresPerPixel(longEdge: longEdge)
    }

    /// The kernels' g0…g7, (σ red, σ green, σ blue, knot) per knot with σ per pixel, then grainColor.
    static func kernelArguments(
        amount: Double, size: Double, color: Double, longEdge: Double, structure: GrainStructure? = nil
    ) -> [Any] {
        let s = scale(amount: amount, size: size, longEdge: longEdge)
        let rows = structure.map(table) ?? zip(knotValues, logExposureKnots).map { (sigma: $0, knot: $1) }
        return rows.map { CIVector($0.sigma * s, w: $0.knot) } + [color]
    }

    /// The σ table at a structure's tone knots: the datasheet σ there times the tone factor.
    private static func table(_ structure: GrainStructure) -> [(sigma: SIMD3<Double>, knot: Double)] {
        zip(structure.toneLogExposure, structure.toneFactor).map { knot, factor in
            (sigmaD48(logExposure: SIMD3(repeating: knot)) * factor, knot)
        }
    }

    /// Piecewise-linear interpolation of per-layer `values` at `knots`, held at the ends (the kernel's `densitySigma`).
    private static func interpolated(_ values: [SIMD3<Double>], at x: SIMD3<Double>, knots: [Double]) -> SIMD3<Double> {
        var sigma = values[0]
        for i in 0..<(knots.count - 1) {
            let t = (x - knots[i]) / (knots[i + 1] - knots[i])
            sigma += (values[i + 1] - values[i]) * simd_clamp(t, .zero, .one)
        }
        return sigma
    }

    private static func scale(amount: Double, size: Double, longEdge: Double) -> Double {
        amount * size * selwynScale(pixelPitchMicrometres: FilmLook.micrometresPerPixel(longEdge: longEdge))
    }

    private static let knotValues = (0..<logExposureKnots.count).map { SIMD3(sigmaD48Red[$0], sigmaD48Green[$0], sigmaD48Blue[$0]) }
}

extension Kernels {
    /// Grain noise over `extent`: rgb = independent zero-mean, unit-variance values per pixel and
    /// layer, white, deterministic for `seed` (kernel `grainNoise`).
    func grainNoise(_ extent: CGRect, seed: Double) throws -> CIImage {
        try run(grainNoise, extent, [seed])
    }

    /// Grain noise with a stock's structure (kernel `grainStructureNoise`): fine clumps plus smooth blotches, lengths in
    /// film µm times `size`. Fine grain keeps its variance per pixel (the σ table scales it by Selwyn); the blotches keep
    /// their amplitude per film area, so their gain follows the pixel pitch against the structure's reference pitch.
    func grainNoise(_ extent: CGRect, seed: Double, size: Double, structure: GrainStructure?) throws -> CIImage {
        guard let structure else { return try grainNoise(extent, seed: seed, size: size) }
        let pitch = FilmLook.micrometresPerPixel(longEdge: max(extent.width, extent.height))
        let fine = size * structure.fineSigmaMicrometres / pitch
        let cells = structure.cellMicrometres.map { size * $0 / pitch }
        let blotchGain = pitch / structure.referencePitchMicrometres
        let gains = structure.cellShares.map { $0.squareRoot() * blotchGain }
        return try run(
            grainStructureNoise, extent,
            [
                seed, fine >= Grain.minimumClumpSigmaPixels ? fine : 0, CIVector(x: cells[0], y: cells[1], z: 0, w: 0),
                CIVector(x: structure.fineShare.squareRoot(), y: gains[0], z: gains[1], w: 0),
            ])
    }

    /// `grainNoise` blurred into clumps for grain `size` (`Grain.clumpSigmaPixels`) in one pass (kernel `grainClumpNoise`).
    func grainNoise(_ extent: CGRect, seed: Double, size: Double) throws -> CIImage {
        let sigma = Grain.clumpSigmaPixels(size: size, longEdge: max(extent.width, extent.height))
        guard sigma >= Grain.minimumClumpSigmaPixels else { return try grainNoise(extent, seed: seed) }
        return try run(grainClumpNoise, extent, [seed, sigma])
    }
}
