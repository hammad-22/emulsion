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
    /// Extra stops for a small source, fading out as the clipped share of its surround rises over `smallSourceShares`: a
    /// bare bulb is brighter per area than a lit panel, and a small clipped core carries less light into the glow per
    /// unit of its true radiance; artistic, calibrated so real lamps' rims match the film's (docs/FILM-THEORY.md §6.1).
    static let highlightEnergySmallSourceStops = 4.0
    static let smallSourceShares = 0.0005...0.005
    /// Share of the clip level where a pixel counts as fully clipped: night iPhone DNGs saturate at 0.90–1.0 of the
    /// computed clip level (most clipped pixels, three files measured).
    static let highlightEnergyFullShare = 0.9
    /// Most halvings before the surround's blur, which only needs to be coarse.
    static let surroundMaxHalvings = 6
    /// Largest boosted layer exposure: 2^15 keeps the half-float glow finite (kernel `halationSourceClipped`).
    static let maxSourceExposure = 32768.0

    /// Clipped light c = scene · smoothstep(start, full, brightest channel) (kernel `highlightClippedLight`).
    static func clippedLight(_ scene: SIMD3<Double>, energy: SIMD4<Double>) -> SIMD3<Double> {
        scene * FilmModel.smoothstep(energy.y, energy.z, scene.max())
    }

    /// Boosted source p + gain·max(c, 0): a lamp's gain, 2^(stops + small-source stops) − 1 where little of the surround
    /// is clipped, moving to an extended area's where much is (`halationSourceClipped`).
    static func highlightEnergySource(
        _ scene: SIMD3<Double>, clippedLight: SIMD3<Double>, energy: SIMD4<Double>, surround: Double
    ) -> SIMD3<Double> {
        let small = 1 - FilmModel.smoothstep(smallSourceShares.lowerBound, smallSourceShares.upperBound, surround)
        let lamp = pow(2, energy.x + highlightEnergySmallSourceStops * small) - 1
        let bright = FilmModel.smoothstep(highlightEnergySurround.lowerBound, highlightEnergySurround.upperBound, surround)
        return scene + (lamp + (pow(2, energy.w) - 1 - lamp) * bright) * simd_max(clippedLight, .zero)
    }

    /// The clipped share the surround blurs, from the clipped light's brightest channel: min(max(c / full, 0), 1)
    /// (kernel `highlightSurroundSource`).
    static func clippedShare(brightest: Double, energy: SIMD4<Double>) -> Double {
        min(max(brightest / energy.z, 0), 1)
    }

    /// The kernels' `energy`, (lamp stops, start, full, extended stops); nil when off (no stops or no clip level).
    static func highlightEnergy(stops: Double, clipLevel: Double?) -> SIMD4<Double>? {
        guard stops > 0, let clipLevel, clipLevel > 0 else { return nil }
        return clippedRange(clipLevel: clipLevel) + SIMD4(stops, 0, 0, min(highlightEnergyExtendedStops, stops))
    }

    /// The kernels' `small`: (small-source stops, the clipped shares over which they fade out, 0).
    static var smallSourceArguments: SIMD4<Double> {
        SIMD4(highlightEnergySmallSourceStops, smallSourceShares.lowerBound, smallSourceShares.upperBound, 0)
    }

    /// `highlightEnergy` without the stops: what the clipped light and the surround depend on.
    static func clippedRange(clipLevel: Double) -> SIMD4<Double> {
        SIMD4(0, highlightEnergyStartShare * clipLevel, highlightEnergyFullShare * clipLevel, 0)
    }
}
