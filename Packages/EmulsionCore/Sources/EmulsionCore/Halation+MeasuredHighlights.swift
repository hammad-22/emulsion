import Foundation
import simd

/// The film's exposure and halation's source from a measured highlight energy map (MOV-158); mirrors of the kernels
/// `highlightMeasureWeights`, `highlightAddedLight`, `highlightTrueLight` and `halationSourceLowerBound`; see
/// docs/ENGINE.md, "Measured clipped highlights".
extension Halation {
    /// Returned light per unit of exposing light at halation 1 (unbacked) when a measured map gives the clipped light its
    /// true energy. HYPOTHESIS for the device session, range 0.009–0.0125 (`MeasuredReturnSweep`, synthetic): the film's
    /// fringe on unclipped bright areas (about 2 codes) needs about 0.009, window edges (at most 22) allow up to 0.043, an
    /// edge against sky beside the sun (about 76) about 0.027; lamps reach the film's median 67 codes at 0.01 only if they
    /// are 9–9.5 stops over the clip (the simulated views give 5.9). A 3% return (0.05 here) was tested and rejected: lit
    /// unclipped edges fringed about 10 codes. Not calibrated against real bracketed captures.
    static let measuredMaxReturn = 0.01
    /// Brightest working-space channel the true light may reach: 2^13, so its layer exposure stays under
    /// `maxSourceExposure` (the sensitivity rows and the Color control's saturation raise a channel at most 2.6×,
    /// `MeasuredHalationTests.trueLightCapKeepsLayerExposureFinite`) and half float stays finite.
    static let maxTrueLight = 8192.0
    /// Stops halation lifts the light of cells where the darkest frame saturated too, whose reading is only its ceiling
    /// (MOV-204). A statistical fit to the glow just outside 125 lights over a 10-stop ceiling in views of CC0 HDR
    /// panoramas: 0.32 stops rms off the true light's, against 0.54 without; it also helps at ceilings of 5 to 9 stops
    /// (docs/ENGINE.md, "Measured clipped highlights"). Not checked on real captures.
    static let saturatedLiftStops = 1.5
    /// Lowest ceiling the lift applies at: the lowest it was fitted at, 5 stops, less half a stop for a frame whose
    /// calibrated exposure falls short of its nominal one.
    static let saturatedLiftCeilingStops = 4.5

    /// How strongly `light` counts as clipped, smoothstep(start, full, brightest channel): the weight inside
    /// `clippedLight`, for light the kernels weigh without scaling (`highlightMeasureWeights`).
    static func clippedWeight(_ light: SIMD3<Double>, energy: SIMD4<Double>) -> Double {
        FilmModel.smoothstep(energy.y, energy.z, light.max())
    }

    /// The light the true light adds where the develop clipped: w·max(L·q − S′, 0) = max(w·L·q − c, 0) per channel, c the
    /// clipped light (`clippedLight`), w = `clippedWeight(c)` (the clipped weight of S′ wherever it clipped fully), q the
    /// map's light relative to the clip level and L the clip level × the white-balance transform (kernel
    /// `highlightAddedLight`). The measured light replaces Apple's rebuilt clipped light, which moves with white balance
    /// by one factor for every channel (MOV-158), instead of scaling it.
    /// `clippedLight` as the kernel reads it: rgb the light, alpha its soft-clip share (not used here).
    static func addedLight(
        clippedLight: SIMD4<Double>, measuredLight q: SIMD3<Double>, lightTransform: simd_double3x3, energy: SIMD4<Double>
    ) -> SIMD3<Double> {
        let c = simd_max(clippedLight[SIMD3(0, 1, 2)], .zero)
        return simd_max(clippedWeight(c, energy: energy) * (lightTransform * q) - c, .zero)
    }

    /// The scene with the `added` light, p + t·added, t ≤ 1 the largest share keeping the brightest channel within
    /// `maxLight` (kernel `highlightTrueLight`).
    static func trueLight(_ scene: SIMD3<Double>, added: SIMD3<Double>, maxLight: Double = maxTrueLight) -> SIMD3<Double> {
        let d = simd_max(added, .zero)
        let room = max(maxLight - scene.max(), 0)
        return scene + d * min(1, room / max(d.max(), 1e-30))
    }

    /// The light, relative to the clip level, that halation adds to a cell's measured light `q` for the share of it the
    /// darkest frame saturated on (`HighlightEnergyMap.saturatedLiftImage(over:)`).
    static func saturatedLift(_ q: SIMD3<Double>, lowerBoundShare: Double) -> SIMD3<Double> {
        simd_min(q * lowerBoundShare * (exp2(saturatedLiftStops) - 1), SIMD3(repeating: maxTrueLight))
    }

    /// The estimated layer exposure capped per layer at the source the map's lower-bound ceiling gives (the layer
    /// exposure of `trueLight` with the ceiling's light): `Kernels.lowerBoundEstimate`.
    static func cappedEstimate(_ estimated: SIMD3<Double>, ceilingSource: SIMD3<Double>) -> SIMD3<Double> {
        simd_min(estimated, ceilingSource)
    }

    /// Per layer, the measured source where the measurement holds and the larger of the measured and the estimated
    /// layer exposure where it saturated, mixed by the lower-bound share (kernel `halationSourceLowerBound`).
    static func lowerBoundSource(measured: SIMD3<Double>, estimated: SIMD3<Double>, lowerBoundShare: Double) -> SIMD3<Double> {
        measured + (simd_max(measured, estimated) - measured) * lowerBoundShare
    }
}
