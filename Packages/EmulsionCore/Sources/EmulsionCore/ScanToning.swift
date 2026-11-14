import CoreImage
import simd

/// Scan toning (`Adjustments.scanToning`): the look of a typical lab scan of night film, cool and slightly teal
/// shadows, warm highlights and lifted rather than crushed blacks, applied to the displayed print (display-linear P3).
/// ARTISTIC throughout: every constant was chosen by eye, none is measured, and no scanner is modelled. The kernel
/// `scanToning` mirrors this; names match.
enum ScanToning {
    /// Black is lifted to this display-linear value at amount 1 (white stays at 1).
    static let blackLift = 0.01
    /// Added (display-linear P3) at amount 1 where the print is darkest, fading out by `shadowLightness.upperBound`.
    static let shadowTint = SIMD3<Double>(-0.020, 0.006, 0.012)
    /// Added at amount 1 where the print is brightest, fading in over `highlightLightness`.
    static let highlightTint = SIMD3<Double>(0.015, 0.004, -0.020)
    /// Cube-root lightness (of P3 luminance) over which the tints fade.
    static let shadowLightness = 0.0...0.35
    static let highlightLightness = 0.45...0.9

    /// Display-linear P3 `display` toned at `amount` (0…1). The tint is scaled down, one factor for every channel so
    /// its direction is kept, where it would take a channel below 0.
    static func toned(_ display: SIMD3<Double>, amount: Double) -> SIMD3<Double> {
        let lightness = cbrt(max(dot(display, FilmModel.p3Luminance), 0))
        let lifted = display + amount * blackLift * (1 - display)
        let shadow = 1 - FilmModel.smoothstep(shadowLightness.lowerBound, shadowLightness.upperBound, lightness)
        let highlight = FilmModel.smoothstep(highlightLightness.lowerBound, highlightLightness.upperBound, lightness)
        let tint = amount * (shadowTint * shadow + highlightTint * highlight)
        let room = (0..<3).map { tint[$0] < 0 ? max(lifted[$0], 0) / max(-tint[$0], 1e-9) : 1 }
        return lifted + min(1, room.min() ?? 1) * tint
    }
}

extension Kernels {
    /// The displayed print `image` (working space) scan-toned at `amount` (kernel `scanToning`).
    func scanToned(_ image: CIImage, amount: Double) throws -> CIImage {
        try run(scanToning, image.extent, [image, amount])
    }
}
