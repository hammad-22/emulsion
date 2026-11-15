import CoreImage
import EmulsionFixtures
import Foundation
import Testing

@testable import EmulsionCore

/// Halation amount calibrated to the owner's film (MOV-148): no visible halation from ordinary light, halos from lamps.
struct HalationCalibrationTests {
    /// Tungsten 800 without grain, so differences are the halation's.
    static var tungsten800: Adjustments {
        var a = CuratedLooks.tungsten800
        a.grain = 0
        return a
    }

    /// Red display codes (×255) of `scene` rendered at `a` with and without halation.
    static func redCodes(_ scene: CIImage, clip: Double, _ a: Adjustments) throws -> (halation: [Double], none: [Double]) {
        let negative = Negative(image: scene, contract: .sceneReferred, clipLevel: clip)
        var off = a
        off.halation = 0
        let render = { (a: Adjustments) in EmulsionTestCase.codes(try EmulsionTestCase.sharedRenderer.render(negative, a)).map(\.x) }
        return (try render(a), try render(off))
    }

    @Test func sliderMapsToTheScatterShare() {
        let k = Halation.layerReturn(amount: 0.5, backing: .unbacked, greenShare: 0.1)
        #expect(abs(k.x - 0.5 * Halation.maxScatterShare * Halation.baseReturnFraction) < 1e-15)
        #expect(Halation.layerReturn(amount: 1, backing: .unbacked, greenShare: 0.1).x == 0.1 * 0.584)
        #expect(Halation.layerReturn(amount: 0, backing: .unbacked, greenShare: 0.1) == .zero)
    }

    /// The owner's film shows no ordinary-light fringe (median 2 codes, the scene noise). Measured: max 0.8 codes.
    @Test func ordinaryLightLeavesNoVisibleFringe() throws {
        let (width, height) = (800, 200)
        let scene = Fixtures.image(width: width, height: height, space: Fixtures.linearSRGB) { x, _ in
            SIMD3(repeating: x < width / 2 ? 0.18 : 0.36)
        }
        let (halation, none) = try Self.redCodes(scene, clip: 2, Self.tungsten800)
        let worst = zip(halation, none).map { abs($0 - $1) }.max() ?? 0
        #expect(worst <= 2, "red change \(worst) codes")
    }

    /// A clipped lamp on dark ground keeps a halo in the film's p25–p75 range (peak red excess 38–107 codes,
    /// half-width 0.15–0.45 mm; docs/FILM-THEORY.md §6.1). Measured: peak 57 codes, half-width 0.22 mm.
    @Test func clippedLampKeepsAFilmHalo() throws {
        let (size, clip) = (2000, 2.0)
        let mmPerPixel = FilmLook.micrometresPerPixel(longEdge: Double(size)) / 1000
        let lampRadius = 0.05 / mmPerPixel
        let scene = Fixtures.image(width: size, height: size, space: Fixtures.linearSRGB) { x, y in
            hypot(Double(x - size / 2), Double(y - size / 2)) < lampRadius ? SIMD3(repeating: Float(clip)) : SIMD3(repeating: 0.01)
        }
        let (halation, none) = try Self.redCodes(scene, clip: clip, Self.tungsten800)
        let row = (0..<(size / 2)).map { dx in
            let i = EmulsionTestCase.pixel(x: size / 2 + dx, y: size / 2, width: size)
            return (radius: Double(dx), excess: halation[i] - none[i])
        }.filter { $0.radius > lampRadius + 1 }
        let peak = row.map(\.excess).max() ?? 0
        let halfWidth = (row.first { $0.excess < peak / 2 }?.radius ?? 0) * mmPerPixel
        #expect((38...107).contains(peak), "peak red excess \(peak) codes")
        #expect((0.15...0.45).contains(halfWidth), "half-width \(halfWidth) mm")
    }
}
