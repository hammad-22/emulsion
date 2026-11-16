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
    /// Most halvings before the surround's blur, which only needs to be coarse.
    static let surroundMaxHalvings = 6
    /// Largest boosted layer exposure: 2^14 keeps the half-float glow finite (kernel `halationSourceClipped`).
    static let maxSourceExposure = 16384.0

    /// Clipped light c = scene · smoothstep(start, clip, brightest channel) (kernel `highlightClippedLight`).
    static func clippedLight(_ scene: SIMD3<Double>, energy: SIMD4<Double>) -> SIMD3<Double> {
        scene * FilmModel.smoothstep(energy.y, energy.z, scene.max())
    }

    /// Boosted source p + gain·max(c, 0): the lamp's gain where little of the surround is clipped, the extended area's
    /// where much is (`halationSourceClipped`).
    static func highlightEnergySource(
        _ scene: SIMD3<Double>, clippedLight: SIMD3<Double>, energy: SIMD4<Double>, surround: Double
    ) -> SIMD3<Double> {
        let bright = FilmModel.smoothstep(highlightEnergySurround.lowerBound, highlightEnergySurround.upperBound, surround)
        return scene + (energy.x + (energy.w - energy.x) * bright) * simd_max(clippedLight, .zero)
    }

    /// The clipped share smoothstep(start, clip, brightest channel) the surround blurs (kernel `highlightSurroundSource`).
    static func clippedShare(brightest: Double, energy: SIMD4<Double>) -> Double {
        FilmModel.smoothstep(energy.y, energy.z, brightest)
    }

    /// The kernels' `energy`, (2^stops − 1, start, clip, 2^extended − 1); nil when off (no stops or no clip level).
    static func highlightEnergy(stops: Double, clipLevel: Double?) -> SIMD4<Double>? {
        guard stops > 0, let clipLevel, clipLevel > 0 else { return nil }
        let extended = min(highlightEnergyExtendedStops, stops)
        return clippedRange(clipLevel: clipLevel) + SIMD4(pow(2, stops) - 1, 0, 0, pow(2, extended) - 1)
    }

    /// `highlightEnergy` without the stops: what the clipped light and the surround depend on.
    static func clippedRange(clipLevel: Double) -> SIMD4<Double> {
        SIMD4(0, highlightEnergyStartShare * clipLevel, clipLevel, 0)
    }
}
