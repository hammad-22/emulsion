import Foundation
import simd

/// The clipped-highlight estimate (`Adjustments.highlightEnergyStops`); artistic, see docs/ENGINE.md, "Night film".
extension Halation {
    /// Share of the clip level where the estimate starts; artistic.
    static let highlightEnergyStartShare = 0.85
    /// Gaussian sigma of the surround whose clipped share is measured, on the film; artistic.
    static let highlightEnergySurroundSigmaMillimetres = 2.0
    /// Clipped share of the surround over which the boost moves from a lamp's to an extended area's; artistic.
    static let highlightEnergySurround = 0.08...0.3
    /// Boost of an extended clipped area (sky at the sun), in stops, at most the lamp's; artistic, judged on renders.
    static let highlightEnergyExtendedStops = 2.0
    /// Evidence that a clipped source is a bare lamp, not a lit panel, a coloured light or a patch of bright sky (ARTISTIC;
    /// the proper fix is learned clipped-highlight energy, MOV-158). A soft clip (some channels below the clip: warm
    /// string lights, coloured signs) loses `softClipStops`, fading in as the hardness min(c)/max(c) falls through
    /// `hardClipRange`: night lanterns measure 0.94–1.0, a daylight café's string bulbs 0.14–0.69. A lit surround (the
    /// unclipped brightness around it, relative to the clip, over `litSurround`) takes the whole boost away: a clipped
    /// patch inside bright sky measures 0.24–0.26, night sources at most 0.12. A source's size needs no term: the ring
    /// spreads a small core's light thinly.
    static let softClipStops = 6.0
    static let hardClipRange = 0.7...0.95
    static let litSurround = 0.12...0.25
    /// Share of the clip level where a pixel counts as fully clipped: night iPhone DNGs saturate at 0.90–1.0 of the
    /// computed clip level (most clipped pixels, three files measured).
    static let highlightEnergyFullShare = 0.9
    /// Most halvings before the surround's blur, which only needs to be coarse.
    static let surroundMaxHalvings = 6
    /// Largest boosted layer exposure: 2^15 keeps the half-float glow finite (kernel `halationSourceClipped`).
    static let maxSourceExposure = 32768.0

    /// Clipped light c = scene · smoothstep(start, full, brightest channel), and in w its soft-clip share k·Σmax(c, 0)
    /// (kernel `highlightClippedLight`): linear in light, so resampling keeps each pixel's k, weighted by its light.
    static func clippedLight(_ scene: SIMD3<Double>, energy: SIMD4<Double>) -> SIMD4<Double> {
        let c = scene * FilmModel.smoothstep(energy.y, energy.z, scene.max())
        let positive = simd_max(c, .zero)
        return SIMD4(c, softClipShare(positive) * positive.sum())
    }

    /// k = 2^(−softClipStops·(1 − h)) of clipped light c ≥ 0, the hardness h = smoothstep over `hardClipRange` of
    /// min(c)/max(c): 1 when every channel clips.
    static func softClipShare(_ c: SIMD3<Double>) -> Double {
        let hard = FilmModel.smoothstep(hardClipRange.lowerBound, hardClipRange.upperBound, c.min() / max(c.max(), 1e-6))
        return pow(2, -softClipStops * (1 - hard))
    }

    /// Boosted source p + gain·max(c, 0) (`halationSourceClipped`): the soft-clip share k = clippedLight.w / Σc takes
    /// log2 k off the lamp's stops, never below 0, so 2^stops = max(2^lamp·k, 1). The gain is a lamp's, 2^stops − 1,
    /// moving to an extended area's, 2^min(extended, stops) − 1, where much of the surround is clipped, and none in a lit
    /// surround. `surround` = (clipped share, unclipped brightness).
    static func highlightEnergySource(
        _ scene: SIMD3<Double>, clippedLight: SIMD4<Double>, energy: SIMD4<Double>, surround: SIMD2<Double>
    ) -> SIMD3<Double> {
        let c = simd_max(SIMD3(clippedLight.x, clippedLight.y, clippedLight.z), .zero)
        let share = min(max(clippedLight.w / max(c.sum(), 1e-6), 0), 1)
        let scale = max(pow(2, energy.x) * share, 1)
        let lit = FilmModel.smoothstep(litSurround.lowerBound, litSurround.upperBound, surround.y)
        let extended = FilmModel.smoothstep(highlightEnergySurround.lowerBound, highlightEnergySurround.upperBound, surround.x)
        let lamp = scale - 1
        let extendedGain = min(pow(2, energy.w), scale) - 1
        return scene + (lamp + (extendedGain - lamp) * extended) * (1 - lit) * c
    }

    /// The layer exposure a boosted source (`highlightEnergySource`, here in display-linear P3) feeds the glow:
    /// max(sensitivity · saturated(p), 0), capped at `maxSourceExposure` (kernel `halationSourceClipped`).
    static func cappedSourceExposure(_ boosted: SIMD3<Double>, model: FilmModel, saturation: Double) -> SIMD3<Double> {
        simd_min(simd_max(model.sensitivity * FilmModel.saturated(boosted, saturation), .zero), SIMD3(repeating: maxSourceExposure))
    }

    /// The surround's source per pixel (kernel `highlightSurroundSource`): (clipped share w = min(max(c) / full, 1), the
    /// unclipped brightness min(max(scene) / full, 1)·(1 − w)).
    static func surroundSource(clippedLight: SIMD3<Double>, scene: SIMD3<Double>, energy: SIMD4<Double>) -> SIMD2<Double> {
        let w = min(max(clippedLight.max() / energy.z, 0), 1)
        return SIMD2(w, min(max(scene.max() / energy.z, 0), 1) * (1 - w))
    }

    /// The kernels' `energy`, (lamp stops, start, full, extended stops); nil when off (no stops or no clip level).
    static func highlightEnergy(stops: Double, clipLevel: Double?) -> SIMD4<Double>? {
        guard stops > 0, let clipLevel, clipLevel > 0 else { return nil }
        return clippedRange(clipLevel: clipLevel) + SIMD4(stops, 0, 0, min(highlightEnergyExtendedStops, stops))
    }

    /// `highlightClippedLight`'s `soft`: (stops, hardness range, 0).
    static let softClipArgument = SIMD4(softClipStops, hardClipRange.lowerBound, hardClipRange.upperBound, 0)
    /// `halationSourceClipped`'s `lit`: (0, brightness range, 0).
    static let litArgument = SIMD4(0, litSurround.lowerBound, litSurround.upperBound, 0)

    /// `highlightEnergy` without the stops: what the clipped light and the surround depend on.
    static func clippedRange(clipLevel: Double) -> SIMD4<Double> {
        SIMD4(0, highlightEnergyStartShare * clipLevel, highlightEnergyFullShare * clipLevel, 0)
    }
}
