import CoreImage
import simd

/// Scan toning (`Adjustments.scanToning`): the look of a typical lab scan of night film, cool and slightly teal
/// shadows and warm highlights, applied to the displayed print (display-linear P3). Multiplicative, so black stays
/// black (the owner's scans measure L* 1–2 at the 1st percentile, MOV-148), and the scanner's black point sits
/// slightly into the shadows. ARTISTIC throughout: every constant was chosen by eye against the owner's scans, none is
/// measured, and no scanner is modelled. The kernel `scanToning` mirrors this; names match.
enum ScanToning {
    /// Channel gains at amount 1 where the print is darkest, fading out by `shadowLightness.upperBound`. Their P3
    /// luminance is 1.001, so the tone is kept.
    static let shadowGain = SIMD3<Double>(0.88, 1.03, 1.10)
    /// Channel gains at amount 1 where the print is brightest, fading in over `highlightLightness`. P3 luminance 1.000.
    static let highlightGain = SIMD3<Double>(1.08, 0.99, 0.86)
    /// Cube-root lightness (of P3 luminance) over which the gains fade.
    static let shadowLightness = 0.0...0.5
    static let highlightLightness = 0.5...0.95
    /// The scanner's black point at amount 1 (display-linear): it maps to 0 and 1 stays 1; what falls below is clamped
    /// at 0.
    static let blackPoint = 0.0015

    /// Display-linear P3 `display` toned at `amount` (0…1).
    static func toned(_ display: SIMD3<Double>, amount: Double) -> SIMD3<Double> {
        let lightness = cbrt(max(dot(display, FilmModel.p3Luminance), 0))
        let shadow = 1 - FilmModel.smoothstep(shadowLightness.lowerBound, shadowLightness.upperBound, lightness)
        let highlight = FilmModel.smoothstep(highlightLightness.lowerBound, highlightLightness.upperBound, lightness)
        let toned = display * (1 + amount * ((shadowGain - 1) * shadow + (highlightGain - 1) * highlight))
        let black = amount * blackPoint
        return simd_max((toned - black) / (1 - black), .zero)
    }
}

extension Kernels {
    /// The displayed print `image` (working space) scan-toned at `amount` (kernel `scanToning`).
    func scanToned(_ image: CIImage, amount: Double) throws -> CIImage {
        try run(scanToning, image.extent, [image, amount])
    }
}
