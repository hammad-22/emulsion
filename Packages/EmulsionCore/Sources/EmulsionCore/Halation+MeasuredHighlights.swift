import Foundation
import simd

/// The film's exposure and halation's source from a measured highlight energy map (MOV-158); mirrors of the kernels
/// `highlightMeasureWeights`, `highlightTrueLight` and `halationSourceLowerBound`; see docs/ENGINE.md, "Measured
/// clipped highlights".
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

    /// How strongly `light` counts as clipped, smoothstep(start, full, brightest channel): the weight inside
    /// `clippedLight`, for light the kernels weigh without scaling (`highlightMeasureWeights`).
    static func clippedWeight(_ light: SIMD3<Double>, energy: SIMD4<Double>) -> Double {
        FilmModel.smoothstep(energy.y, energy.z, light.max())
    }

    /// The scene with its clipped light c brought back up by the measured stops, p + t·max(c, 0)·(2^stops − 1), t ≤ 1 the
    /// largest share keeping the brightest channel within `maxLight` (kernel `highlightTrueLight`).
    static func trueLight(
        _ scene: SIMD3<Double>, clippedLight: SIMD3<Double>, stops: SIMD3<Double>, maxLight: Double = maxTrueLight
    ) -> SIMD3<Double> {
        let added = simd_max(clippedLight, .zero) * (SIMD3(exp2(stops.x), exp2(stops.y), exp2(stops.z)) - 1)
        let room = max(maxLight - scene.max(), 0)
        return scene + added * min(1, room / max(added.max(), 1e-30))
    }

    /// The estimated layer exposure capped per layer at the source the map's lower-bound ceiling gives (the layer
    /// exposure of `trueLight` at the ceiling's stops): `Kernels.lowerBoundEstimate`.
    static func cappedEstimate(_ estimated: SIMD3<Double>, ceilingSource: SIMD3<Double>) -> SIMD3<Double> {
        simd_min(estimated, ceilingSource)
    }

    /// Per layer, the measured source where the measurement holds and the larger of the measured and the estimated
    /// layer exposure where it saturated, mixed by the lower-bound share (kernel `halationSourceLowerBound`).
    static func lowerBoundSource(measured: SIMD3<Double>, estimated: SIMD3<Double>, lowerBoundShare: Double) -> SIMD3<Double> {
        measured + (simd_max(measured, estimated) - measured) * lowerBoundShare
    }
}
