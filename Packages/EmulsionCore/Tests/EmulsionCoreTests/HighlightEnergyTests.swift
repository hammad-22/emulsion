import CoreImage
import EmulsionFixtures
import Foundation
import Testing
import simd

@testable import EmulsionCore

/// The clipped-highlight estimate (MOV-148): kernels against mirrors, small and extended sources, preview sizes.
struct HighlightEnergyTests {
    /// Working-space light (Core Image's linear sRGB) → linear P3, the kernels' `toP3`.
    private static let p3FromWorking = InputColorSpace.linearP3.toWorking.inverse

    /// The glow of `scene` with the estimate at `stops` (none at 0), reading `highlights` or its own.
    static func estimatedGlow(
        _ scene: CIImage, stops: Double, clip: Double, highlights: ClippedHighlights? = nil, saturation: Double = 1
    ) throws -> CIImage {
        let kernels = EmulsionTestCase.kernels
        let estimate = try Halation.highlightEnergy(stops: stops, clipLevel: clip).map { energy in
            let own = try highlights ?? kernels.clippedHighlights(of: scene, clipLevel: clip)
            return (energy: energy, highlights: own)
        }
        return try kernels.halationGlow(of: scene, model: FilmLook.stock, saturation: saturation, estimate: estimate)
    }

    /// Chromatic and neutral scene light with brightest channels from 0.3 to 1.5 × `clip` (working space).
    private static func clipSweep(clip: Double) -> [SIMD3<Float>] {
        (0..<64).flatMap { i -> [SIMD3<Float>] in
            let v = Float((0.3 + 1.2 * Double(i) / 63) * clip)
            return [SIMD3(v, v, v), SIMD3(v, 0.4 * v, 0.1 * v), SIMD3(0.2 * v, v, 0.6 * v)]
        }
    }

    /// Measured: 1e-7 relative.
    @Test func clippedLightAndSurroundSourceMatchTheirMirrors() throws {
        let clip = 2.0
        let colors = Self.clipSweep(clip: clip)
        let scene = Fixtures.row(colors, space: Fixtures.linearSRGB)
        let energy = Halation.clippedRange(clipLevel: clip)
        let kernels = EmulsionTestCase.kernels
        let clipped = Fixtures.linear(try kernels.clippedLight(of: scene, clipLevel: clip))
        let surround = Fixtures.linear(try kernels.run(kernels.highlightSurroundSource, scene.extent, [scene, CIVector(energy)]))
        for (i, color) in colors.enumerated() {
            let rgb = SIMD3<Double>(color)
            let expected = Halation.clippedLight(rgb, energy: energy)
            #expect(simd_reduce_max(simd_abs(clipped[i] - expected)) <= 1e-5 * max(rgb.max(), 1), "\(rgb): \(clipped[i]) vs \(expected)")
            let u = Halation.relativeBrightness(brightest: rgb.max(), energy: energy)
            #expect(abs(surround[i].x - u) < 1e-5, "\(rgb): \(surround[i].x) vs \(u)")
        }
    }

    /// Own clipped light (full size) or a preview's, at surrounds and frame keys around both fades. Measured: 3e-7.
    @Test(arguments: [(0.0, 0.0), (0.15, 0.0), (0.5, 0.0), (0.0, 0.12), (0.0, 0.3)], [false, true])
    func highlightEnergySourceMatchesItsMirror(_ brightness: (surround: Double, frame: Double), _ resizedClippedLight: Bool) throws {
        let surroundBrightness = brightness.surround
        let (clip, stops) = (2.0, 6.0)
        let colors = Self.clipSweep(clip: clip)
        let energy = try #require(Halation.highlightEnergy(stops: stops, clipLevel: clip))
        let clippedLight = colors.map { color in
            resizedClippedLight
                ? SIMD3<Float>(0.3 * color.z, 0.5 * color.x, 0.1 * color.y)
                : SIMD3<Float>(Halation.clippedLight(SIMD3<Double>(color), energy: energy))
        }
        let scene = Fixtures.row(colors, space: Fixtures.linearSRGB)
        let clipped = Fixtures.row(clippedLight, space: Fixtures.linearSRGB)
        let surround = Fixtures.image(width: colors.count, height: 1, space: Fixtures.linearSRGB) { _, _ in
            SIMD3(repeating: Float(surroundBrightness))
        }
        let frameKey = Fixtures.image(width: 1, height: 1, space: Fixtures.linearSRGB) { _, _ in
            SIMD3(repeating: Float(brightness.frame))
        }.clampedToExtent()
        let kernels = EmulsionTestCase.kernels
        let model = FilmLook.tungstenStock
        let source = try kernels.run(
            kernels.halationSourceClipped, scene.extent,
            [scene, clipped, surround, frameKey] + CIVector.rows(of: model.sensitivity) + [1.0, CIVector(energy)])
        var worst = 0.0
        for (i, measured) in Fixtures.linear(source).enumerated() {
            let boosted = Halation.highlightEnergySource(
                SIMD3(colors[i]), clippedLight: SIMD3(clippedLight[i]), energy: energy, surround: surroundBrightness,
                frameKey: brightness.frame)
            let expected = simd_max(model.sensitivity * (Self.p3FromWorking * boosted), .zero)
            worst = max(worst, simd_reduce_max(simd_abs(measured - expected)) / max(expected.max(), 1e-6))
        }
        #expect(worst < 1e-5, "relative error \(worst)")
    }

    /// A clip level of 2^7 at 10 stops boosts light to 2^17, past half float's 65504.
    @Test func extremeEstimateKeepsTheGlowFinite() throws {
        let (clip, stops, size) = (128.0, 10.0, 200)
        let radius = Float(4 * Halation.pixelsPerBaseThickness(longEdge: Double(size)))
        let lamp = SceneFixtures.disc(size: size, radius: radius, light: SIMD3(repeating: Float(clip)), background: 0)
        let image = try Self.estimatedGlow(lamp, stops: stops, clip: clip, saturation: 1.5)
        // Rendered by the renderer's own context, in its half-float working format, into a half-float buffer.
        let rendered = try EmulsionTestCase.sharedRenderer.materialize(Negative(image: image, contract: .sceneReferred))
        let values = Fixtures.linear(rendered.image).flatMap { [$0.x, $0.y, $0.z] }
        #expect(values.allSatisfy { $0.isFinite })
        let peak = values.max() ?? 0
        #expect(peak > 0.5 * Halation.maxSourceExposure && peak <= 2.01 * Halation.maxSourceExposure, "peak \(peak)")
        let negative = Negative(image: lamp, contract: .sceneReferred, clipLevel: clip)
        var a = HalationTests.adjustments(1, .unbacked)
        a.highlightEnergyStops = stops
        a.color = 1
        let codes = EmulsionTestCase.codes(try EmulsionTestCase.sharedRenderer.render(negative, a))
        #expect(codes.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite })
    }

    /// Added glow, preview vs full size: measured +1.3%, +7.5%, +3.1%; own pixels 3%, 45%, 80% (ENGINE.md).
    @Test(arguments: [3.0, 6.0, 12.0])
    func previewKeepsTheBoostOfSmallLamps(_ radius: Double) throws {
        let (width, height, clip, stops) = (4032, 3024, 2.0, 4.0)
        let renderer = EmulsionTestCase.sharedRenderer
        let scene = Fixtures.image(width: width, height: height, space: Fixtures.linearSRGB) { x, y in
            hypot(Double(x - width / 2), Double(y - height / 2)) < radius ? SIMD3(repeating: Float(clip)) : SIMD3(repeating: 0.01)
        }
        let full = Negative(image: scene, contract: .sceneReferred, clipLevel: clip)
        func addedGlow(_ negative: Negative) throws -> Double {
            let pixelArea = pow(Double(width) / negative.size.width, 2)
            func glow(_ stops: Double) throws -> Double {
                let image = try Self.estimatedGlow(negative.image, stops: stops, clip: clip, highlights: negative.clippedHighlights)
                return Fixtures.linear(image).reduce(0) { $0 + $1.x } * pixelArea
            }
            return try glow(stops) - glow(0)
        }
        let preview = try renderer.preview(full, longestEdge: 1200, clippedLight: renderer.measureClippedLight(of: full))
        let atFullSize = try addedGlow(full)
        let inPreview = try addedGlow(preview)
        #expect(atFullSize > 0 && abs(inPreview / atFullSize - 1) < 0.1, "full size \(atFullSize), preview \(inPreview)")
        let ownClippedLight = try addedGlow(Negative(image: preview.image, contract: .sceneReferred, clipLevel: clip))
        if radius == 3 { #expect(ownClippedLight < 0.1 * atFullSize, "preview's own clipped light \(ownClippedLight)") }
    }

    /// Without the clamp the boosted source fell 0.16 below the plain one next to the lamp.
    @Test func resampledClippedLightNeverDarkensTheSource() throws {
        let (width, height, clip, stops) = (4032, 3024, 2.0, 4.0)
        let renderer = EmulsionTestCase.sharedRenderer
        let scene = Fixtures.image(width: width, height: height, space: Fixtures.linearSRGB) { x, y in
            hypot(Double(x - width / 2), Double(y - height / 2)) < 6 ? SIMD3(repeating: Float(clip)) : SIMD3(repeating: 0.18)
        }
        let full = Negative(image: scene, contract: .sceneReferred, clipLevel: clip)
        let preview = try renderer.preview(full, longestEdge: 1200, clippedLight: renderer.measureClippedLight(of: full))
        let highlights = try #require(preview.clippedHighlights)
        let window = CGRect(x: 600 - 24, y: 450 - 24, width: 48, height: 48)
        func crop(_ image: CIImage) -> [SIMD3<Double>] {
            Fixtures.linear(image.cropped(to: window).transformed(by: CGAffineTransform(translationX: -window.minX, y: -window.minY)))
        }
        #expect((crop(highlights.light).map { $0.min() }.min() ?? 0) < 0, "the resampled light rings below 0")
        let kernels = EmulsionTestCase.kernels
        let exposure = CIVector.rows(of: FilmLook.stock.sensitivity) + [1.0]
        let energy = try #require(Halation.highlightEnergy(stops: stops, clipLevel: clip))
        let boosted = crop(
            try kernels.run(
                kernels.halationSourceClipped, preview.image.extent,
                [preview.image, highlights.light, highlights.surround, highlights.frameKey] + exposure + [CIVector(energy)]))
        let plain = crop(try kernels.run(kernels.halationSource, preview.image.extent, [preview.image] + exposure))
        let worst = zip(boosted, plain).map { ($0 - $1).min() }.min() ?? 0
        #expect(worst > -1e-4, "boosted source below the plain one by \(-worst)")
    }

    @Test func measuredClippedLightKeepsTwoPreviewSizes() throws {
        let renderer = EmulsionTestCase.sharedRenderer
        let full = Negative(image: SceneFixtures.highlightPoint(size: 800, level: 2), contract: .sceneReferred, clipLevel: 2)
        let light = try #require(try renderer.measureClippedLight(of: full))
        let previews = try [400, 300, 200, 400].map { try renderer.preview(full, longestEdge: CGFloat($0), clippedLight: light) }
        #expect(light.keptHighlightExtents == [previews[2].image.extent, previews[0].image.extent])
        #expect(light.keptHighlightExtents.count == ClippedLight.keptExtents)
    }

    /// The glow of `scene` with the estimate at `stops` (clip level `clip`) and without it.
    private static func glowWithAndWithoutEstimate(
        _ scene: CIImage, stops: Double, clip: Double
    ) throws -> (estimated: [SIMD3<Double>], plain: [SIMD3<Double>]) {
        (
            Fixtures.linear(try Self.estimatedGlow(scene, stops: stops, clip: clip)),
            Fixtures.linear(try Self.estimatedGlow(scene, stops: 0, clip: clip))
        )
    }

    /// The lamp's own glow at its centre (field's glow subtracted), with the estimate over without.
    private static func lampBoost(shareOfClip: Double, field: Double, stops: Double) throws -> Double {
        let (clip, size) = (3.0, 400)
        let radius = Float(Halation.pixelsPerBaseThickness(longEdge: Double(size)))
        func scene(_ lamp: Double) -> CIImage {
            SceneFixtures.disc(size: size, radius: radius, light: SIMD3(repeating: Float(lamp * clip)), background: Float(field * clip))
        }
        let (estimated, plain) = try glowWithAndWithoutEstimate(scene(shareOfClip), stops: stops, clip: clip)
        let fieldOnly = try glowWithAndWithoutEstimate(scene(field), stops: 0, clip: clip).plain
        let centre = EmulsionTestCase.pixel(x: size / 2, y: size / 2, width: size)
        return (estimated[centre].y - fieldOnly[centre].y) / (plain[centre].y - fieldOnly[centre].y)
    }

    /// Measured: within 0.01% on black, 2.0% on the field (its glow subtracted in half float).
    @Test(arguments: [1.0, 1.4], [0.0, 0.02])
    func lampOnADarkSurroundGetsTheFullBoost(_ shareOfClip: Double, _ field: Double) throws {
        let stops = 6.0
        let ratio = try Self.lampBoost(shareOfClip: shareOfClip, field: field, stops: stops)
        #expect(abs(ratio / pow(2, stops) - 1) < (field > 0 ? 0.03 : 0.001), "ratio \(ratio)")
    }

    /// The same lamp on a bright surround (half the clip level, a daylight sky around a clipped cloud) gets no boost.
    @Test func lampOnABrightSurroundGetsNoBoost() throws {
        let ratio = try Self.lampBoost(shareOfClip: 1, field: 0.5, stops: 6)
        #expect(abs(ratio - 1) < 1e-3, "ratio \(ratio)")
    }

    /// A lamp on dark ground, half the frame away from a bright field: the frame's mean brightness decides.
    @Test(arguments: [(0.0, 64.0), (0.6, 1.0)])
    func brightScenesGateTheBoost(_ scenario: (fieldShareOfClip: Double, expectedBoost: Double)) throws {
        let (clip, stops, size) = (3.0, 6.0, 400)
        let radius = Halation.pixelsPerBaseThickness(longEdge: Double(size))
        func scene(lamp: Bool) -> CIImage {
            Fixtures.image(width: size, height: size, space: Fixtures.linearSRGB) { x, y in
                if lamp && hypot(Double(x - 320), Double(y - size / 2)) < radius { return SIMD3(repeating: Float(clip)) }
                return SIMD3(repeating: x < size / 2 ? Float(scenario.fieldShareOfClip * clip) : 0)
            }
        }
        let centre = EmulsionTestCase.pixel(x: 320, y: size / 2, width: size)
        let lamp = try Self.glowWithAndWithoutEstimate(scene(lamp: true), stops: stops, clip: clip)
        let field = Fixtures.linear(try Self.estimatedGlow(scene(lamp: false), stops: 0, clip: clip))[centre].y
        let boost = (lamp.estimated[centre].y - field) / (lamp.plain[centre].y - field)
        #expect(abs(boost / scenario.expectedBoost - 1) < 0.02, "boost \(boost)")
    }

    /// The mean the gate reads matches `relativeBrightness` averaged over the frame, within the blur's edge effects.
    @Test func frameKeyIsTheFramesMeanRelativeBrightness() throws {
        let (clip, size) = (3.0, 400)
        let scene = Fixtures.image(width: size, height: size, space: Fixtures.linearSRGB) { x, _ in
            SIMD3(repeating: x < size / 2 ? Float(0.6 * clip) : 0)
        }
        let highlights = try EmulsionTestCase.kernels.clippedHighlights(of: scene, clipLevel: clip)
        let key = Fixtures.linear(highlights.frameKey.cropped(to: CGRect(x: 0, y: 0, width: 1, height: 1)))[0].x
        #expect(abs(key - 0.3) < 0.01, "frame key \(key)")
    }

    @Test func extendedClippedAreaGetsNoBoost() throws {
        let (clip, stops) = (3.0, 6.0)
        let field = Fixtures.image(width: 96, height: 64, space: Fixtures.linearSRGB) { _, _ in SIMD3(repeating: Float(1.4 * clip)) }
        let (estimated, plain) = try Self.glowWithAndWithoutEstimate(field, stops: stops, clip: clip)
        let ratios = zip(estimated, plain).map { $0.y / $1.y }
        #expect(ratios.allSatisfy { abs($0 - 1) < 1e-3 }, "\(ratios.min() ?? 0)…\(ratios.max() ?? 0)")
        let below = Fixtures.image(width: 96, height: 64, space: Fixtures.linearSRGB) { _, _ in
            SIMD3(repeating: Float(Halation.highlightEnergyStartShare * clip * 0.99))
        }
        let unboosted = try Self.glowWithAndWithoutEstimate(below, stops: stops, clip: clip)
        #expect(unboosted.estimated == unboosted.plain)

        let size = 400
        let radius = Float(20 * Halation.pixelsPerBaseThickness(longEdge: Double(size)))
        let wall = Negative(
            image: SceneFixtures.disc(size: size, radius: radius, light: SIMD3(repeating: Float(clip))), contract: .sceneReferred,
            clipLevel: clip)
        var a = HalationTests.adjustments(1, .unbacked)
        let before = EmulsionTestCase.codes(try EmulsionTestCase.sharedRenderer.render(wall, a))
        a.highlightEnergyStops = stops
        let after = EmulsionTestCase.codes(try EmulsionTestCase.sharedRenderer.render(wall, a))
        let centre = EmulsionTestCase.pixel(x: size / 2, y: size / 2, width: size)
        #expect(simd_reduce_max(simd_abs(after[centre] - before[centre])) < 0.5, "\(before[centre]) → \(after[centre])")
    }

    @Test func highlightEnergyOffIsTheRenderWithout() throws {
        let renderer = EmulsionTestCase.sharedRenderer
        let point = SceneFixtures.highlightPoint(size: 200, level: 1)
        let unclipped = Negative(image: point, contract: .sceneReferred)
        let clipped = Negative(image: point, contract: .sceneReferred, clipLevel: 1)
        var a = HalationTests.adjustments(1, .unbacked)
        let before = EmulsionTestCase.codes(try renderer.render(unclipped, a))
        #expect(EmulsionTestCase.codes(try renderer.render(clipped, a)) == before)
        a.highlightEnergyStops = 6
        #expect(EmulsionTestCase.codes(try renderer.render(unclipped, a)) == before)
        let estimated = EmulsionTestCase.codes(try renderer.render(clipped, a))
        let ring = EmulsionTestCase.pixel(x: 100 + 9, y: 100, width: 200)
        #expect(estimated[ring].x > before[ring].x + 5, "ring \(before[ring]) → \(estimated[ring])")
        let corner = EmulsionTestCase.pixel(x: 2, y: 2, width: 200)
        #expect(abs(estimated[corner].x - before[corner].x) < 0.5)
    }
}
