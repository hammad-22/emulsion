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

    /// On the CPU, all four channels: the clipped light carries its soft-clip share in alpha. The suite's GPU contexts stay
    /// the shared renderer's and the fixtures' (MOV-127).
    private static let rgbaReadback = CIContext(options: [
        .workingColorSpace: Fixtures.linearSRGB, .workingFormat: CIFormat.RGBAf, .useSoftwareRenderer: true,
    ])

    static func rgba(_ image: CIImage) -> [SIMD4<Double>] {
        let (width, height) = (Int(image.extent.width), Int(image.extent.height))
        var values = [SIMD4<Float>](repeating: .zero, count: width * height)
        rgbaReadback.render(
            image, toBitmap: &values, rowBytes: width * 16, bounds: image.extent, format: .RGBAf, colorSpace: Fixtures.linearSRGB)
        return (0..<height).reversed().flatMap { row in values[(row * width)..<(row * width + width)].map(SIMD4<Double>.init) }
    }

    /// A row of four-channel values, as a clipped light stores them.
    private static func rgbaRow(_ values: [SIMD4<Float>]) -> CIImage {
        CIImage(
            bitmapData: values.withUnsafeBytes { Data($0) }, bytesPerRow: values.count * 16,
            size: CGSize(width: values.count, height: 1), format: .RGBAf, colorSpace: Fixtures.linearSRGB)
    }

    /// Measured: 1e-7 relative.
    @Test func clippedLightAndSurroundSourceMatchTheirMirrors() throws {
        let clip = 2.0
        let colors = Self.clipSweep(clip: clip)
        let scene = Fixtures.row(colors, space: Fixtures.linearSRGB)
        let energy = Halation.clippedRange(clipLevel: clip)
        let kernels = EmulsionTestCase.kernels
        let light = try kernels.clippedLight(of: scene, clipLevel: clip)
        let clipped = Self.rgba(light)
        let surround = Fixtures.linear(try kernels.run(kernels.highlightSurroundSource, scene.extent, [light, scene, CIVector(energy)]))
        for (i, color) in colors.enumerated() {
            let rgb = SIMD3<Double>(color)
            let expected = Halation.clippedLight(rgb, energy: energy)
            #expect(simd_reduce_max(simd_abs(clipped[i] - expected)) <= 1e-5 * max(rgb.max(), 1), "\(rgb): \(clipped[i]) vs \(expected)")
            let u = Halation.surroundSource(clippedLight: SIMD3(expected.x, expected.y, expected.z), scene: rgb, energy: energy)
            #expect(simd_reduce_max(simd_abs(SIMD2(surround[i].x, surround[i].y) - u)) < 1e-5, "\(rgb): \(surround[i]) vs \(u)")
        }
    }

    /// Own clipped light (full size) or a preview's (any colour and soft-clip share), at clipped shares and lit surrounds
    /// dark, in their fades and full. Measured: 3e-7.
    @Test(arguments: [SIMD2(0.0, 0.0), SIMD2(0.15, 0.0), SIMD2(0.5, 0.0), SIMD2(0.0, 0.35), SIMD2(0.0, 0.6)], [false, true])
    func highlightEnergySourceMatchesItsMirror(_ surroundValue: SIMD2<Double>, _ resizedClippedLight: Bool) throws {
        let (clip, stops) = (2.0, 6.0)
        let colors = Self.clipSweep(clip: clip)
        let energy = try #require(Halation.highlightEnergy(stops: stops, clipLevel: clip))
        let clippedLight = colors.enumerated().map { i, color in
            let c = SIMD3<Float>(0.3 * color.z, 0.5 * color.x, 0.1 * color.y)
            return resizedClippedLight
                ? SIMD4(c, Float(1 + i % 7) / 7 * c.sum())
                : SIMD4<Float>(Halation.clippedLight(SIMD3<Double>(color), energy: energy))
        }
        let scene = Fixtures.row(colors, space: Fixtures.linearSRGB)
        let clipped = Self.rgbaRow(clippedLight)
        let surround = Fixtures.image(width: colors.count, height: 1, space: Fixtures.linearSRGB) { _, _ in
            SIMD3(Float(surroundValue.x), Float(surroundValue.y), 0)
        }
        let kernels = EmulsionTestCase.kernels
        let model = FilmLook.tungstenStock
        let source = try kernels.run(
            kernels.halationSourceClipped, scene.extent,
            [scene, clipped, surround] + CIVector.rows(of: model.sensitivity)
                + [1.0, CIVector(energy), CIVector(Halation.litArgument)])
        var worst = 0.0
        for (i, measured) in Fixtures.linear(source).enumerated() {
            let boosted = Halation.highlightEnergySource(
                SIMD3(colors[i]), clippedLight: SIMD4(clippedLight[i]), energy: energy, surround: surroundValue)
            let expected = Halation.cappedSourceExposure(Self.p3FromWorking * boosted, model: model, saturation: 1)
            worst = max(worst, simd_reduce_max(simd_abs(measured - expected)) / max(expected.max(), 1e-6))
        }
        #expect(worst < 1e-5, "relative error \(worst)")
    }

    /// Below `softClipStops`, a coloured (soft) clip once got negative stops, a gain near −1, and lost almost all its light
    /// (Capy review of #74): the estimate never darkens a source, kernel or mirror.
    @Test(arguments: [0.5, 1.0, 5.0])
    func softClipBelowItsStopsNeverLosesLight(_ stops: Double) throws {
        let clip = 2.0
        let colors = Self.clipSweep(clip: clip)
        let energy = try #require(Halation.highlightEnergy(stops: stops, clipLevel: clip))
        let scene = Fixtures.row(colors, space: Fixtures.linearSRGB)
        let kernels = EmulsionTestCase.kernels
        let highlights = try kernels.clippedHighlights(of: scene, clipLevel: clip)
        let exposure = CIVector.rows(of: FilmLook.stock.sensitivity) + [1.0]
        let boosted = Fixtures.linear(
            try kernels.run(
                kernels.halationSourceClipped, scene.extent,
                [scene, highlights.light, highlights.surround] + exposure
                    + [CIVector(energy), CIVector(Halation.litArgument)]))
        let plain = Fixtures.linear(try kernels.run(kernels.halationSource, scene.extent, [scene] + exposure))
        let worst = zip(boosted, plain).map { ($0 - $1).min() / max($1.max(), 1e-6) }.min() ?? -1
        #expect(worst > -1e-3, "boosted source below the plain one by \(-worst) of it")
        for color in colors {
            let rgb = SIMD3<Double>(color)
            let source = Halation.highlightEnergySource(
                rgb, clippedLight: Halation.clippedLight(rgb, energy: energy), energy: energy, surround: .zero)
            #expect((source - rgb).min() >= 0, "\(rgb) boosted to \(source)")
        }
    }

    /// A clip level of 2^7 at 10 stops boosts light to 2^17, past half float's 65504.
    @Test func extremeEstimateKeepsTheGlowFinite() throws {
        let (clip, stops, size) = (128.0, 10.0, 200)
        let radius = Float(4 * Self.pixelsPerTenthMillimetre(size))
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

    /// Added glow, preview vs full size: measured −1.2%, +0.6%, +0.3%; with the preview's own pixels 23%, 45%, 84% (ENGINE.md).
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
        print(
            String(
                format: "HALATION preview %.0f px lamp: %+.1f%%, own pixels %.0f%%", radius, 100 * (inPreview / atFullSize - 1),
                100 * ownClippedLight / atFullSize))
        if radius == 3 { #expect(ownClippedLight < 0.5 * atFullSize, "preview's own clipped light \(ownClippedLight)") }
    }

    /// A white lamp with a coloured 2 px fringe, or white and red pixels alternating: a preview pixel mixing them once
    /// took the hardness of the mixed colour and lost the soft-clip stops (Capy review of #74). Added glow, preview over
    /// full size, at the curated looks' stops: measured 0.998 and 0.985 (before: 0.42 and 0.018).
    @Test(arguments: [false, true])
    func previewKeepsTheBoostOfColouredLamps(_ checkered: Bool) throws {
        let (width, height, clip, stops) = (4032, 3024, 2.0, 8.8)
        let renderer = EmulsionTestCase.sharedRenderer
        let white = SIMD3<Float>(repeating: Float(clip))
        let red = SIMD3<Float>(Float(clip), 0.1 * Float(clip), 0.05 * Float(clip))
        let scene = Fixtures.image(width: width, height: height, space: Fixtures.linearSRGB) { x, y in
            let r = hypot(Double(x - width / 2), Double(y - height / 2))
            guard r < 8 else { return SIMD3(repeating: 0.01) }
            return checkered ? ((x + y) % 2 == 0 ? white : red) : (r < 6 ? white : red)
        }
        let full = Negative(image: scene, contract: .sceneReferred, clipLevel: clip)
        func addedGlow(_ negative: Negative) throws -> Double {
            let pixelArea = pow(Double(width) / negative.size.width, 2)
            func glow(_ stops: Double) throws -> Double {
                let image = try Self.estimatedGlow(negative.image, stops: stops, clip: clip, highlights: negative.clippedHighlights)
                return Fixtures.linear(image).reduce(0) { $0 + $1.sum() } * pixelArea
            }
            return try glow(stops) - glow(0)
        }
        let preview = try renderer.preview(full, longestEdge: 1200, clippedLight: renderer.measureClippedLight(of: full))
        let atFullSize = try addedGlow(full)
        let inPreview = try addedGlow(preview)
        #expect(atFullSize > 0 && abs(inPreview / atFullSize - 1) < 0.05, "full size \(atFullSize), preview \(inPreview)")
    }

    /// The preview's clipped light is a tent-weighted average of the measured one, never below 0, so the boosted source
    /// never falls below the plain one (Lanczos ringing fell 0.16 below it, and clamping that added 16% to a 3 px lamp).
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
        #expect((crop(highlights.light).map { $0.min() }.min() ?? -1) >= 0, "the resampled light never rings below 0")
        let kernels = EmulsionTestCase.kernels
        let exposure = CIVector.rows(of: FilmLook.stock.sensitivity) + [1.0]
        let energy = try #require(Halation.highlightEnergy(stops: stops, clipLevel: clip))
        let boosted = crop(
            try kernels.run(
                kernels.halationSourceClipped, preview.image.extent,
                [preview.image, highlights.light, highlights.surround] + exposure
                    + [CIVector(energy), CIVector(Halation.litArgument)]))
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
        let radius = Float(3 * Self.pixelsPerTenthMillimetre(size))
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

    /// The same lamp in front of a lit, unclipped surround (half the clip level) gets no boost: a clipped patch inside a
    /// bright area is not a lamp.
    @Test func lampOnALitSurroundGetsNoBoost() throws {
        let ratio = try Self.lampBoost(shareOfClip: 1, field: 0.5, stops: 6)
        #expect(abs(ratio - 1) < 0.01, "ratio \(ratio)")
    }

    /// Image pixels per 0.1 mm on the film for an image of `size` px on its long edge.
    static func pixelsPerTenthMillimetre(_ size: Int) -> Double { 0.1 / Halation.millimetresPerPixel(longEdge: Double(size)) }

    /// A clipped field gets the extended boost: its glow is 1 + (2^extended − 1)·clipped share of the plain one.
    @Test func extendedClippedAreaGetsTheExtendedBoost() throws {
        let (clip, stops) = (3.0, 6.0)
        let field = Fixtures.image(width: 96, height: 64, space: Fixtures.linearSRGB) { _, _ in SIMD3(repeating: Float(1.4 * clip)) }
        let (estimated, plain) = try Self.glowWithAndWithoutEstimate(field, stops: stops, clip: clip)
        let ratios = zip(estimated, plain).map { $0.y / $1.y }
        let expected = pow(2, Halation.highlightEnergyExtendedStops)
        #expect(ratios.allSatisfy { abs($0 / expected - 1) < 1e-3 }, "\(ratios.min() ?? 0)…\(ratios.max() ?? 0)")
        let below = Fixtures.image(width: 96, height: 64, space: Fixtures.linearSRGB) { _, _ in
            SIMD3(repeating: Float(Halation.highlightEnergyStartShare * clip * 0.99))
        }
        let unboosted = try Self.glowWithAndWithoutEstimate(below, stops: stops, clip: clip)
        #expect(unboosted.estimated == unboosted.plain)

        let size = 400
        let radius = Float(20 * Self.pixelsPerTenthMillimetre(size))
        let wall = Negative(
            image: SceneFixtures.disc(size: size, radius: radius, light: SIMD3(repeating: Float(clip))), contract: .sceneReferred,
            clipLevel: clip)
        var a = HalationTests.adjustments(1, .unbacked)
        let before = EmulsionTestCase.codes(try EmulsionTestCase.sharedRenderer.render(wall, a))
        a.highlightEnergyStops = stops
        let after = EmulsionTestCase.codes(try EmulsionTestCase.sharedRenderer.render(wall, a))
        let centre = EmulsionTestCase.pixel(x: size / 2, y: size / 2, width: size)
        print("HALATION wall centre \(before[centre]) → \(after[centre])")
        // E′ = E(1 + 4k)/(1 + k) inside the field: measured 0.75 codes, under a visible change.
        #expect(simd_reduce_max(simd_abs(after[centre] - before[centre])) < 1, "\(before[centre]) → \(after[centre])")
    }

    @Test func highlightEnergyOffIsTheRenderWithout() throws {
        let renderer = EmulsionTestCase.sharedRenderer
        let point = SceneFixtures.highlightPoint(size: 200, level: 1)
        let unclipped = Negative(image: point, contract: .sceneReferred)
        let clipped = Negative(image: point, contract: .sceneReferred, clipLevel: 1)
        var a = HalationTests.adjustments(1, .unbacked)
        let before = EmulsionTestCase.codes(try renderer.render(unclipped, a))
        #expect(EmulsionTestCase.codes(try renderer.render(clipped, a)) == before)
        a.highlightEnergyStops = 9
        #expect(EmulsionTestCase.codes(try renderer.render(unclipped, a)) == before)
        let estimated = EmulsionTestCase.codes(try renderer.render(clipped, a))
        let ring = EmulsionTestCase.pixel(x: 100 + 4, y: 100, width: 200)  // 0.18 mm outside the 3 px point
        #expect(estimated[ring].x > before[ring].x + 5, "ring \(before[ring]) → \(estimated[ring])")
        let corner = EmulsionTestCase.pixel(x: 2, y: 2, width: 200)
        #expect(abs(estimated[corner].x - before[corner].x) < 0.5)
    }
}
