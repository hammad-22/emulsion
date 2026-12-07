import CoreImage
import simd

/// Scan toning (`Adjustments.scanToning`), mirrored by the kernel `scanToning`; artistic, see docs/ENGINE.md.
enum ScanToning {
    /// Channel gains at amount 1 in the shadows and highlights; P3 luminance ≈ 1 keeps the tone.
    static let shadowGain = SIMD3<Double>(0.88, 1.03, 1.10)
    static let highlightGain = SIMD3<Double>(1.08, 0.99, 0.86)
    /// Cube-root lightness (of P3 luminance) over which the gains fade.
    static let shadowLightness = 0.0...0.5
    static let highlightLightness = 0.5...0.95
    /// Display-linear value the scanner sets to black at amount 1; below it clamps at 0.
    static let blackPoint = 0.0015

    /// Display-linear P3 `display` toned at `amount` (0…1).
    static func toned(_ display: SIMD3<Double>, amount: Double) -> SIMD3<Double> {
        let lightness = cbrt(max(dot(display, FilmModel.p3Luminance), 0))
        let shadow = 1 - FilmModel.smoothstep(shadowLightness.lowerBound, shadowLightness.upperBound, lightness)
        let highlight = FilmModel.smoothstep(highlightLightness.lowerBound, highlightLightness.upperBound, lightness)
        let shadowChange: SIMD3<Double> = (shadowGain - 1) * shadow
        let highlightChange: SIMD3<Double> = (highlightGain - 1) * highlight
        let gain: SIMD3<Double> = 1 + amount * (shadowChange + highlightChange)
        let toned: SIMD3<Double> = display * gain
        let black = amount * blackPoint
        return simd_max((toned - black) / (1 - black), .zero)
    }
}
