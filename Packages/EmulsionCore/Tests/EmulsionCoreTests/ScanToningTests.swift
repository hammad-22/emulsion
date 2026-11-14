import CoreImage
import EmulsionFixtures
import Testing
import simd

@testable import EmulsionCore

/// Scan toning (MOV-148), an artistic grade of the displayed print: the kernel matches its Swift mirror, it never
/// takes a channel below zero, and it does what it says (lifted, cooler shadows; warmer highlights).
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

    @Test func liftsAndCoolsShadowsAndWarmsHighlights() {
        let black = ScanToning.toned(.zero, amount: 1)
        #expect(black.y > 0 && black.z > black.x, "black \(black)")
        let shadow = ScanToning.toned(SIMD3(repeating: 0.01), amount: 1)
        #expect(shadow.z > shadow.x, "shadow \(shadow)")
        let highlight = ScanToning.toned(SIMD3(repeating: 0.8), amount: 1)
        #expect(highlight.x > highlight.z, "highlight \(highlight)")
        // Lightness 0.39, between the shadow and highlight ranges: only lifted.
        let between = ScanToning.toned(SIMD3(repeating: 0.06), amount: 1)
        #expect(simd_reduce_max(simd_abs(between - SIMD3(repeating: 0.06 + 0.01 * 0.94))) < 1e-12, "\(between)")
    }
}
