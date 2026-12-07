import CoreImage
import EmulsionFixtures
import Foundation
import Testing
import simd

@testable import EmulsionCore

/// The lab build's isolated-effect views (MOV-179, `Renderer+LabViews.swift`).
struct LabViewTests {
    private static let flat = Double(Float(LabIsolatedEffect.flatValue))

    /// A scene that shows `effect`, with it on.
    private static func scene(for effect: LabIsolatedEffect, size: Int) -> (Negative, Adjustments) {
        var a = Adjustments()
        a.seed = 4_000_123
        switch effect {
        case .halation:
            (a.halation, a.backing) = (1, .unbacked)
            let edge = SceneFixtures.edge(width: size, height: size * 2 / 3, bright: 1.5, dark: 0.05)
            return (Negative(image: edge, contract: .sceneReferred), a)
        case .grain:
            return (Negative(image: SceneFixtures.gradientScene(width: size, height: size * 2 / 3), contract: .sceneReferred), a)
        case .lightLeak:
            (a.lightLeak, a.lightLeakVariation) = (0.6, 3)
            return (Negative(image: SceneFixtures.gradientScene(width: size, height: size * 2 / 3), contract: .sceneReferred), a)
        }
    }

    private static func view(_ effect: LabIsolatedEffect, size: Int, gainStops: Double = 0) throws -> [SIMD3<Double>] {
        let (negative, a) = scene(for: effect, size: size)
        return Fixtures.linear(try EmulsionTestCase.sharedRenderer.render(negative, a, isolating: effect, gainStops: gainStops))
    }

    @Test(arguments: LabIsolatedEffect.allCases)
    func anEffectThatIsOffShowsTheFlatValue(effect: LabIsolatedEffect) throws {
        let (negative, on) = Self.scene(for: effect, size: 300)
        let pixels = Fixtures.linear(
            try EmulsionTestCase.sharedRenderer.render(negative, effect.off(on), isolating: effect, gainStops: 8))
        #expect(pixels.allSatisfy { $0 == SIMD3(repeating: Self.flat) })
    }

    /// The view is the two renders' signed difference, × the gain, around the flat value; flat exactly where they agree.
    /// The renders as the view reads them: each rendered alone into the renderer's half-float buffer.
    @Test(arguments: LabIsolatedEffect.allCases)
    func theViewIsTheDifferenceOfTheTwoRenders(effect: LabIsolatedEffect) throws {
        let (negative, a) = Self.scene(for: effect, size: 300)
        let renderer = EmulsionTestCase.sharedRenderer
        let on = Fixtures.linear(try renderer.materialized(renderer.render(negative, a)))
        let off = Fixtures.linear(try renderer.materialized(renderer.render(negative, effect.off(a))))
        let view = try Self.view(effect, size: 300, gainStops: 3)
        var (worst, changed) = (0.0, 0)
        for i in view.indices {
            let expected = LabIsolatedEffect.view(on: on[i], off: off[i], gainStops: 3)
            worst = max(worst, simd_reduce_max(abs(view[i] - expected)))
            if on[i] == off[i] {
                #expect(view[i] == SIMD3(repeating: Self.flat))
            } else if simd_reduce_max(abs(on[i] - off[i])) * 8 > 1e-6 {
                changed += 1
                #expect(view[i] != SIMD3(repeating: Self.flat))
            }
        }
        print(String(format: "LAB VIEW %@: worst |view − mirror| %.2g, %d of %d pixels changed", "\(effect)", worst, changed, view.count))
        #expect(worst < 1e-6)
        #expect(changed > view.count / 100)
    }

    /// The view as the app shows it (`Renderer.cgImage`) is, to the 8-bit code, the difference of the two renders each
    /// rendered alone, through the Swift mirror. Built as one graph with the renders as intermediates, Core Image
    /// evaluated it one of two ways depending on what the context had rendered before or beside it: rendered first, the
    /// grain view of this photo came out up to 10 codes off, and it moved between identical requests when other renders
    /// of the photo ran beside it (MOV-179; RenderVariantTests.anIsolatedViewIsTheSameBesideOtherRenders).
    @Test(arguments: LabIsolatedEffect.allCases)
    func theViewTheAppShowsIsTheDifferenceOfTheTwoRenders(effect: LabIsolatedEffect) throws {
        let renderer = EmulsionTestCase.sharedRenderer
        let photo = try #require(
            CIContext(options: [.useSoftwareRenderer: true])
                .jpegRepresentation(of: SceneFixtures.patches(), colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!))
        let negative = try renderer.preview(renderer.developer.develop(photo, maxDimension: 512), longestEdge: 512)
        var a = Adjustments()
        a.lightLeak = effect == .lightLeak ? 0.6 : 0
        // The view first: rendered after the two renders, the one graph came out right.
        let shown = try Self.codes(renderer.cgImage(renderer.render(negative, a, isolating: effect, gainStops: 3)))
        let on = Fixtures.linear(try renderer.materialized(renderer.render(negative, a)))
        let off = Fixtures.linear(try renderer.materialized(renderer.render(negative, effect.off(a))))
        let (width, height) = (Int(negative.image.extent.width), Int(negative.image.extent.height))
        let mirror = Fixtures.image(width: width, height: height, space: Fixtures.linearSRGB) { x, y in
            SIMD3<Float>(LabIsolatedEffect.view(on: on[y * width + x], off: off[y * width + x], gainStops: 3))
        }
        let expected = try Self.codes(renderer.cgImage(mirror))
        let worst = zip(shown, expected).map { abs(Int($0) - Int($1)) }.max() ?? 0
        print("LAB VIEW \(effect) as the app shows it: worst \(worst) codes off the mirror")
        // One code: the mirror enters the context as floats, the kernel's result doesn't.
        #expect(worst <= 1)
    }

    private static func codes(_ image: CGImage) throws -> [UInt8] { [UInt8](try #require(image.dataProvider?.data) as Data) }

    /// Halation darkens around the lamp as well as brightening it, so the view goes both ways around the flat value.
    @Test func halationsViewIsSigned() throws {
        let view = try Self.view(.halation, size: 300, gainStops: 4)
        #expect(view.contains { $0.x > Self.flat + 1e-3 })
        #expect(view.contains { simd_reduce_min($0) < Self.flat - 1e-4 })
    }

    @Test(arguments: LabIsolatedEffect.allCases)
    func theViewIsDeterministic(effect: LabIsolatedEffect) throws {
        #expect(try Self.view(effect, size: 300, gainStops: 2) == Self.view(effect, size: 300, gainStops: 2))
    }

    /// A preview and a render three times larger agree, block-averaged (halation and the leak are sized to the frame).
    /// Grain is per pixel at every size, so only its mean is compared. Measured worst / mean: halation 1.3e-4 / 4e-7,
    /// light leak 9.8e-3 / 2.4e-5 (at its sharpest edges), grain mean 6e-6.
    @Test(arguments: LabIsolatedEffect.allCases)
    func previewAndLargerRenderAgree(effect: LabIsolatedEffect) throws {
        let (small, factor) = (210, 3)
        let preview = try Self.view(effect, size: small)
        let large = try Self.view(effect, size: small * factor)
        let width = small
        let height = preview.count / width
        let largeWidth = small * factor
        var worst = 0.0
        var means = (SIMD3<Double>.zero, SIMD3<Double>.zero)
        for y in 0..<height {
            for x in 0..<width {
                var sum = SIMD3<Double>.zero
                for dy in 0..<factor { for dx in 0..<factor { sum += large[(y * factor + dy) * largeWidth + x * factor + dx] } }
                let block = sum / Double(factor * factor)
                worst = max(worst, simd_reduce_max(abs(block - preview[y * width + x])))
                means.0 += preview[y * width + x]
                means.1 += block
            }
        }
        let meanDifference = simd_reduce_max(abs(means.0 - means.1)) / Double(width * height)
        print(String(format: "LAB VIEW %@ preview vs 3× block mean: worst %.3g, mean %.3g", "\(effect)", worst, meanDifference))
        #expect(meanDifference < 2e-3)
        if effect != .grain { #expect(worst < 0.02) }
    }

    @Test func theDigicamProcessHasNoIsolatedViews() throws {
        var a = Adjustments.defaults(for: .digicam)
        a.seed = 3
        let negative = Negative(image: SceneFixtures.gradientScene(), contract: .sceneReferred)
        #expect(throws: EmulsionError.renderFailed) {
            try EmulsionTestCase.sharedRenderer.render(negative, a, isolating: .grain)
        }
    }

    @Test func theGainIsClampedToItsRange() {
        #expect(LabIsolatedEffect.gain(stops: 0) == 1)
        #expect(LabIsolatedEffect.gain(stops: 3) == 8)
        #expect(LabIsolatedEffect.gain(stops: 20) == 256)
        #expect(LabIsolatedEffect.gain(stops: -9) == 0.25)
    }
}
