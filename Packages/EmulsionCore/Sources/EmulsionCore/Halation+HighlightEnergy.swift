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
    /// Evidence that a clipped source is a bare lamp, not a lit panel, a coloured light or a specular glint (ARTISTIC; the
    /// proper fix is learned clipped-highlight energy, MOV-158). A soft clip (some channels below the clip: warm string
    /// lights, coloured signs) loses `softClipStops`, fading in as the hardness min(c)/max(c) falls through
    /// `hardClipRange`; a lit surround (the unclipped brightness around it, relative to the clip, over `litSurround`)
    /// loses `litSurroundStops`. A source's size needs no term: the ring spreads a small core's light thinly.
    static let softClipStops = 3.0
    static let hardClipRange = 0.5...0.9
    static let litSurroundStops = 3.0
    static let litSurround = 0.2...0.5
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

    /// Boosted source p + gain·max(c, 0): a lamp's gain, 2^stops − 1, less the soft-clip and lit-surround stops, moving to
    /// an extended area's where much of the surround is clipped (`halationSourceClipped`). `surround` = (clipped share,
    /// unclipped brightness).
    static func highlightEnergySource(
        _ scene: SIMD3<Double>, clippedLight: SIMD3<Double>, energy: SIMD4<Double>, surround: SIMD2<Double>
    ) -> SIMD3<Double> {
        let c = simd_max(clippedLight, .zero)
        let hard = FilmModel.smoothstep(hardClipRange.lowerBound, hardClipRange.upperBound, c.min() / max(c.max(), 1e-6))
        let lit = FilmModel.smoothstep(litSurround.lowerBound, litSurround.upperBound, surround.y)
        let stops = energy.x - softClipStops * (1 - hard) - litSurroundStops * lit
        let extended = FilmModel.smoothstep(highlightEnergySurround.lowerBound, highlightEnergySurround.upperBound, surround.x)
        let lamp = pow(2, stops) - 1
        return scene + (lamp + (pow(2, min(energy.w, stops)) - 1 - lamp) * extended) * c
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

    /// The kernels' `soft` and `lit`: (stops, range, 0).
    static var evidenceArguments: [SIMD4<Double>] {
        [
            SIMD4(softClipStops, hardClipRange.lowerBound, hardClipRange.upperBound, 0),
            SIMD4(litSurroundStops, litSurround.lowerBound, litSurround.upperBound, 0),
        ]
    }

    /// `highlightEnergy` without the stops: what the clipped light and the surround depend on.
    static func clippedRange(clipLevel: Double) -> SIMD4<Double> {
        SIMD4(0, highlightEnergyStartShare * clipLevel, highlightEnergyFullShare * clipLevel, 0)
    }
}
