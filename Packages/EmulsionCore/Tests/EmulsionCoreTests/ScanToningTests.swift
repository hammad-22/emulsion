import CoreImage
import EmulsionFixtures
import Testing
import simd

@testable import EmulsionCore

/// Scan toning (MOV-148), an artistic grade of the displayed print: the kernel matches its Swift mirror, it never
/// takes a channel below zero, keeps black black, and it does what it says (cooler shadows, warmer highlights).
struct ScanToningTests {
    /// Display-linear P3 test colors: a gray ramp from black to white and dark and bright saturated colors.
    static let colors: [SIMD3<Double>] =
        (0...32).map { SIMD3(repeating: pow(Double($0) / 32, 2.2)) }
        + [SIMD3(0.02, 0.002, 0.002), SIMD3(0.002, 0.02, 0.002), SIMD3(0.002, 0.002, 0.02), SIMD3(0.9, 0.3, 0.05), SIMD3(0.1, 0.4, 0.95)]

    @Test(arguments: [0.4, 1])
    func kernelMatchesItsMirror(_ amount: Double) throws {
        let image = Fixtures.row(Self.colors.map { SIMD3<Float>($0) }, space: SceneFixtures.linearP3)
        let toned = Fixtures.encodedFloats(try EmulsionTestCase.kernels.scanToned(image, amount: amount), space: SceneFixtures.linearP3)
        for (measured, color) in zip(toned, Self.colors) {
            let expected = ScanToning.toned(color, amount: amount)
            #expect(simd_reduce_max(simd_abs(measured - expected)) < 2e-5, "\(color): \(measured) vs \(expected)")
        }
    }

    @Test func neverNegativeAndOffIsIdentity() {
        for color in Self.colors {
            #expect(ScanToning.toned(color, amount: 0) == color)
            for amount in [0.5, 1.0] { #expect(ScanToning.toned(color, amount: amount).min() >= 0, "\(color) at \(amount)") }
        }
    }

    /// The owner's scans keep black at L* 1–2 (MOV-148): toning never lifts it.
    @Test(arguments: [0, 0.25, 0.5, 1])
    func blackStaysBlack(_ amount: Double) {
        #expect(ScanToning.toned(.zero, amount: amount) == .zero)
        // At or below the black point (display-linear) is black too.
        #expect(ScanToning.toned(SIMD3(repeating: ScanToning.blackPoint * amount * 0.9), amount: amount) == .zero)
    }

    /// White maps to the highlight gains (with the black point's stretch), nothing beyond them.
    @Test(arguments: [0.5, 1])
    func whiteMapsToTheHighlightGains(_ amount: Double) {
        let black = amount * ScanToning.blackPoint
        let expected = (1 + amount * (ScanToning.highlightGain - 1) - black) / (1 - black)
        #expect(simd_reduce_max(simd_abs(ScanToning.toned(.one, amount: amount) - expected)) < 1e-12)
    }

    @Test func gainsKeepTheTone() {
        for gain in [ScanToning.shadowGain, ScanToning.highlightGain] {
            #expect(abs(dot(gain, FilmModel.p3Luminance) - 1) < 0.002, "\(gain)")
        }
    }

    @Test func coolsShadowsAndWarmsHighlights() {
        let shadow = ScanToning.toned(SIMD3(repeating: 0.01), amount: 1)
        #expect(shadow.z > shadow.y && shadow.y > shadow.x, "shadow \(shadow)")
        let highlight = ScanToning.toned(SIMD3(repeating: 0.8), amount: 1)
        #expect(highlight.x > highlight.y && highlight.y > highlight.z, "highlight \(highlight)")
    }
}
