import Foundation
import simd

/// The clipped-highlight estimate (`Adjustments.highlightEnergyStops`); artistic, see docs/ENGINE.md, "Night film".
extension Halation {
    /// Share of the clip level where the estimate starts; artistic.
    static let highlightEnergyStartShare = 0.85
    /// Gaussian sigma of the surround whose brightness is measured, in base thicknesses (1.4 mm); artistic.
    static let highlightEnergySurroundSigma = 10.0
    /// Surround brightness over which the boost fades from full to none; artistic.
    static let highlightEnergySurround = 0.08...0.3
    /// Frame mean of `relativeBrightness` over which the boost fades out (bright scenes); artistic, see ENGINE.md.
    static let highlightEnergyFrameKey = 0.09...0.15
    /// Most halvings before the surround's blur, which only needs to be coarse.
    static let surroundMaxHalvings = 6
    /// Largest boosted layer exposure: 2^14 keeps the half-float glow finite (kernel `halationSourceClipped`).
    static let maxSourceExposure = 16384.0

    /// Clipped light c = scene · smoothstep(start, clip, brightest channel) (kernel `highlightClippedLight`).
    static func clippedLight(_ scene: SIMD3<Double>, energy: SIMD4<Double>) -> SIMD3<Double> {
        scene * FilmModel.smoothstep(energy.y, energy.z, scene.max())
    }

    /// Boosted source p + (2^stops − 1)·s·g·max(c, 0), s from `surround`, g from `frameKey` (`halationSourceClipped`).
    static func highlightEnergySource(
        _ scene: SIMD3<Double>, clippedLight: SIMD3<Double>, energy: SIMD4<Double>, surround: Double, frameKey: Double
    ) -> SIMD3<Double> {
        let bright = FilmModel.smoothstep(highlightEnergySurround.lowerBound, highlightEnergySurround.upperBound, surround)
        let brightScene = FilmModel.smoothstep(highlightEnergyFrameKey.lowerBound, highlightEnergyFrameKey.upperBound, frameKey)
        return scene + energy.x * (1 - bright) * (1 - brightScene) * simd_max(clippedLight, .zero)
    }

    /// Brightness relative to the clip level, clamped to 0…1 (kernel `highlightSurroundSource`).
    static func relativeBrightness(brightest: Double, energy: SIMD4<Double>) -> Double {
        min(max(brightest / energy.z, 0), 1)
    }

    /// The kernels' `energy`, (2^stops − 1, start, clip, 0); nil when off (no stops or no clip level).
    static func highlightEnergy(stops: Double, clipLevel: Double?) -> SIMD4<Double>? {
        guard stops > 0, let clipLevel, clipLevel > 0 else { return nil }
        return clippedRange(clipLevel: clipLevel) + SIMD4(pow(2, stops) - 1, 0, 0, 0)
    }

    /// `highlightEnergy` without the stops: what the clipped light and the surround depend on.
    static func clippedRange(clipLevel: Double) -> SIMD4<Double> {
        SIMD4(0, highlightEnergyStartShare * clipLevel, clipLevel, 0)
    }
}
