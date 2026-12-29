import CoreImage
import EmulsionFixtures
import Foundation
import Testing
import simd

@testable import EmulsionCore

/// The measured highlight energy map on the GPU (MOV-158): the map build and halation's measured source against their
/// mirrors, the map's orientation, and the lower bounds.
struct MeasuredHalationTests {
    private static let clip = HighlightTruthScenes.clipLevel
    private static let energy = Halation.clippedRange(clipLevel: clip)
    private static let p3FromWorking = InputColorSpace.linearP3.toWorking.inverse
    private static let kernels = EmulsionTestCase.kernels

    /// Pixels top row first as a float image (alpha 1 unless given), in `space` (nil: raw values, as for the mask).
    static func image(_ rgb: [SIMD3<Float>], alpha: [Float]? = nil, width: Int, height: Int, space: CGColorSpace?) -> CIImage {
        var pixels = [Float]()
        pixels.reserveCapacity(rgb.count * 4)
        for (i, c) in rgb.enumerated() { pixels += [c.x, c.y, c.z, alpha?[i] ?? 1] }
        return CIImage(
            bitmapData: pixels.withUnsafeBytes { Data($0) }, bytesPerRow: width * 16, size: CGSize(width: width, height: height),
            format: .RGBAf, colorSpace: space)
    }

    static func gpuMap(_ scene: HighlightTruthScenes.Scene, _ capture: HighlightCapture) throws -> HighlightEnergyMap {
        let (w, h) = (scene.width, scene.height)
        return try kernels.highlightEnergyMap(
            scene: image(capture.main, width: w, height: h, space: Fixtures.linearSRGB),
            trueLight: image(capture.trueLight, width: w, height: h, space: Fixtures.linearSRGB),
            saturated: image(capture.saturated.map { SIMD3(repeating: $0 ? 1 : 0) }, width: w, height: h, space: nil), clipLevel: clip,
            source: .darkFrame, ceilingStops: capture.map.ceilingStops)
    }

    /// Layer exposure of a working-space light, as `halationSource` gives it (saturation 1).
    private static func layerExposure(_ source: SIMD3<Double>, model: FilmModel) -> SIMD3<Double> {
        simd_max(model.sensitivity * (p3FromWorking * source), .zero)
    }

    private static var exposure: [Any] { CIVector.rows(of: FilmLook.tungstenStock.sensitivity) + [1.0] }

    /// `map` over `image` at the clip level, as shot (identity white-balance transform).
    private static func measured(_ map: HighlightEnergyMap, light: CIImage, image: CIImage) -> MeasuredHighlights {
        MeasuredHighlights(
            map: map, light: light, clippedScene: image, lightTransform: clip * matrix_identity_double3x3, energy: energy,
            estimateScale: 1)
    }

    /// The true light's cap keeps its layer exposure under the half-float source cap for every stock at the Color
    /// control's top: the largest absolute row sum of sensitivity · saturation · (working → P3), times the cap.
    @Test func trueLightCapKeepsLayerExposureFinite() {
        var gain = 0.0
        for stock in FilmStockChoice.allCases {
            var a = Adjustments()
            a.stock = stock
            a.color = 1
            let (s, luminance) = (a.printSaturation, FilmModel.p3Luminance)
            // saturated(p) = s·p + (1 − s)·Y(p) in every channel.
            let saturation =
                simd_double3x3(diagonal: SIMD3(repeating: s)) + (1 - s) * simd_double3x3(rows: [luminance, luminance, luminance])
            let m = stock.model.sensitivity * saturation * Self.p3FromWorking
            for i in 0..<3 { gain = max(gain, abs(m[0][i]) + abs(m[1][i]) + abs(m[2][i])) }
        }
        print(String(format: "MEASURED true-light cap: layer exposure ≤ %.2f × the brightest channel", gain))
        #expect(gain * Halation.maxTrueLight <= Halation.maxSourceExposure)
    }

    /// Measured: light within 2e-6 relative, shares within 1e-7.
    @Test(arguments: TestEnvironment.highlightScenes(HighlightTruthScenes.all().map(\.name) + ["nightLamps×3"]))
    func gpuMapMatchesItsMirror(sceneName: String) throws {
        let scene =
            sceneName == "nightLamps×3"
            ? HighlightTruthScenes.nightLamps().upsampled(by: 3) : try #require(HighlightTruthScenes.all().first { $0.name == sceneName })
        let capture = scene.capture(darkFrames: [5, 10], addsNoise: true)
        let cpu = capture.map
        let gpu = try Self.gpuMap(scene, capture)
        #expect(gpu.width == cpu.width && gpu.height == cpu.height)
        var (worstRelative, worstAbsolute, worstShare) = (0.0, 0.0, 0.0)
        for y in 0..<cpu.height {
            for x in 0..<cpu.width {
                let (c, g) = (cpu.cell(x: x, y: y), gpu.cell(x: x, y: y))
                for k in 0..<3 {
                    let d = abs(g.light[k] - c.light[k])
                    if c.light[k] > 0.01 {
                        worstRelative = max(worstRelative, d / c.light[k])
                    } else {
                        worstAbsolute = max(worstAbsolute, d)
                    }
                }
                worstShare = max(worstShare, abs(g.lowerBoundShare - c.lowerBoundShare))
            }
        }
        print(
            String(
                format: "MEASURED map GPU vs CPU %@: light relative %.1e, absolute %.1e, share %.1e; unmatched %.4f vs %.4f",
                sceneName, worstRelative, worstAbsolute, worstShare, gpu.unmatchedShare, cpu.unmatchedShare))
        #expect(worstRelative <= 1e-4 && worstAbsolute <= 1e-3 && worstShare <= 1e-3)
        #expect(abs(gpu.clippedShare - cpu.clippedShare) <= 1e-4 && abs(gpu.lowerBoundShare - cpu.lowerBoundShare) <= 1e-4)
        #expect(abs(gpu.unmatchedShare - cpu.unmatchedShare) <= 1e-3)
    }

    /// The largest channel difference between `value` and `expected`, relative to `expected`'s brightest channel.
    static func relativeError(_ value: SIMD3<Double>, _ expected: SIMD3<Double>) -> Double {
        let difference: SIMD3<Double> = simd_abs(value - expected)
        let scale: Double = max(expected.max(), 1e-6)
        return difference.max() / scale
    }

    /// Chromatic light from 0.3 to 4 × the clip, its clipped light, and measured light (up to 2^14 of the clip, past the
    /// cap, carried by a white-balance transform with cross terms) and shares per pixel: the added and true light, its
    /// halation source and the lower bound. Measured: 1e-7.
    @Test func trueLightAndLowerBoundSourcesMatchTheirMirrors() throws {
        let count = 96
        let colors = (0..<count).map { i -> SIMD3<Float> in
            let v = Float((0.3 + 3.7 * Double(i) / Double(count - 1)) * Self.clip)
            return [SIMD3(v, v, v), SIMD3(v, 0.4 * v, 0.1 * v), SIMD3(0.2 * v, v, 0.6 * v)][i % 3]
        }
        let stops = (0..<count).map { i -> SIMD3<Float> in
            let base = SIMD3<Float>(Float(i % 7), Float(i % 5) * 1.5, Float(i % 11) * 0.9)
            let extra: Float = i % 13 == 0 ? 8 : 0
            return base + SIMD3<Float>(repeating: extra)
        }
        let lights = stops.map { SIMD3(exp2($0.x), exp2($0.y), exp2($0.z)) }
        let transform = Self.clip * simd_double3x3(rows: [SIMD3(0.42, 0.05, -0.02), SIMD3(0.03, 0.97, 0.01), SIMD3(-0.04, 0.12, 2.6)])
        let shares = (0..<count).map { Float($0 % 4) / 3 }
        let scene = Self.image(colors, width: count, height: 1, space: Fixtures.linearSRGB)
        let light = try Self.kernels.clippedLight(of: scene, clipLevel: Self.clip)
        let map = Self.image(lights, alpha: shares, width: count, height: 1, space: nil)
        let estimated = Self.image(colors.map { $0 * 7 }, width: count, height: 1, space: Fixtures.linearSRGB)
        let added = try Self.kernels.run(
            Self.kernels.highlightAddedLight, scene.extent, [light, map] + CIVector.rows(of: transform) + [CIVector(Self.energy)])
        let trueLight = try Self.kernels.run(Self.kernels.highlightTrueLight, scene.extent, [scene, added, Halation.maxTrueLight])
        let measured = try Self.kernels.run(Self.kernels.halationSource, scene.extent, [trueLight] + Self.exposure)
        let combined = try Self.kernels.run(Self.kernels.halationSourceLowerBound, scene.extent, [measured, estimated, map])
        let (t, m, c) = (Fixtures.linear(trueLight), Fixtures.linear(measured), Fixtures.linear(combined))
        var (worstTrue, worstMeasured, worstCombined, capped) = (0.0, 0.0, 0.0, 0)
        for i in 0..<count {
            let s = SIMD3<Double>(colors[i])
            let addedLight = Halation.addedLight(
                clippedLight: Halation.clippedLight(s, energy: Self.energy), measuredLight: SIMD3(lights[i]), lightTransform: transform,
                energy: Self.energy)
            let light = Halation.trueLight(s, added: addedLight)
            if light.max() >= Halation.maxTrueLight * 0.999 { capped += 1 }
            worstTrue = max(worstTrue, Self.relativeError(t[i], light))
            let expected = Self.layerExposure(light, model: FilmLook.tungstenStock)
            worstMeasured = max(worstMeasured, Self.relativeError(m[i], expected))
            let lower = Halation.lowerBoundSource(measured: m[i], estimated: SIMD3(colors[i] * 7), lowerBoundShare: Double(shares[i]))
            worstCombined = max(worstCombined, Self.relativeError(c[i], lower))
        }
        print(
            String(
                format: "MEASURED true light relative error %.1e (%d capped), source %.1e, lower bound %.1e", worstTrue, capped,
                worstMeasured, worstCombined))
        #expect(capped > 0 && worstTrue < 1e-5 && worstMeasured < 1e-5 && worstCombined < 1e-5)
    }

    /// An off-centre lamp near the top-left of a 1030 × 601 frame (block 2, a partial top row of cells): its measured
    /// source equals the mirror's, which samples the map top row first; a flipped map would give it nothing.
    @Test func measuredSourceFollowsTheMapsOrientation() throws {
        let (width, height, radius) = (1030, 601, 6)
        let (cx, cy) = (300, 150)
        let truth = (0..<width * height).map { i -> SIMD3<Float> in
            let (dx, dy) = (i % width - cx, i / width - cy)
            return dx * dx + dy * dy <= radius * radius ? SIMD3(1, 0.7, 0.4) * Float(16 * Self.clip) : SIMD3(repeating: 0.01)
        }
        let scene = truth.map { simd_min($0, SIMD3(repeating: Float(Self.clip))) }
        let map = HighlightEnergyMap.measured(
            scene: scene, trueLight: truth, saturated: Array(repeating: false, count: truth.count), width: width, height: height,
            clipLevel: Self.clip, source: .darkFrame, ceilingStops: 8)
        #expect(map.block == 2 && map.height == 301)
        let image = Self.image(scene, width: width, height: height, space: Fixtures.linearSRGB)
        let measured = Self.measured(map, light: try Self.kernels.clippedLight(of: image, clipLevel: Self.clip), image: image)
        let source = try Self.kernels.measuredHalationSource(
            of: try Self.kernels.trueLight(measured), measured, exposure: Self.exposure, estimate: nil)
        let window = CGRect(x: cx - 12, y: height - 1 - cy - 12, width: 25, height: 25)
        let read = Fixtures.linear(
            source.cropped(to: window).transformed(by: CGAffineTransform(translationX: -window.minX, y: -window.minY)))
        var (worst, lampPixels) = (0.0, 0)
        for j in 0..<25 {
            for i in 0..<25 {
                let (x, yTop) = (cx - 12 + i, cy - 12 + (24 - j))
                let s = SIMD3<Double>(scene[yTop * width + x])
                let sampled = map.sampled(atPixelX: x, y: yTop)
                let added = Halation.addedLight(
                    clippedLight: Halation.clippedLight(s, energy: Self.energy), measuredLight: SIMD3(sampled.x, sampled.y, sampled.z),
                    lightTransform: Self.clip * matrix_identity_double3x3, energy: Self.energy)
                let expected = Self.layerExposure(Halation.trueLight(s, added: added), model: FilmLook.tungstenStock)
                if Halation.clippedWeight(s, energy: Self.energy) > 0 { lampPixels += 1 }
                worst = max(worst, Self.relativeError(read[j * 25 + i], expected))
            }
        }
        let centre = map.sampled(atPixelX: cx, y: cy)
        print(
            String(
                format: "MEASURED orientation: lamp centre %.3f × the clip level (red), relative error %.1e over %d lamp pixels",
                centre.x, worst, lampPixels))
        #expect(abs(centre.x - 16) < 0.01 && lampPixels > 100)
        #expect(worst < 1e-5)
    }

    /// nightLamps with one dark frame 6 stops under: the +10 lamp saturates it, so its source is the larger of the
    /// measured and the estimated per layer; the report's shares add up to 1.
    @Test func saturatedLampTakesTheLargerSource() throws {
        let scene = HighlightTruthScenes.nightLamps()
        let capture = scene.capture(darkFrameStops: 6, addsNoise: false)
        let map = capture.map
        #expect(map.hasLowerBounds)
        let image = Self.image(capture.main, width: scene.width, height: scene.height, space: Fixtures.linearSRGB)
        let look = CuratedLooks.nightGlow
        let energy = try #require(Halation.highlightEnergy(stops: look.highlightEnergyStops, clipLevel: Self.clip))
        let highlights = try Self.kernels.clippedHighlights(of: image, clipLevel: Self.clip)
        let measured = Self.measured(map, light: highlights.light, image: image)
        let exposure: [Any] = CIVector.rows(of: look.model.sensitivity) + [look.printSaturation]
        let trueLight = try Self.kernels.trueLight(measured)
        let combined = Fixtures.linear(
            try Self.kernels.measuredHalationSource(of: trueLight, measured, exposure: exposure, estimate: (energy, highlights)))
        let halationLight = try Self.kernels.halationLight(of: trueLight, measured)
        let m = Fixtures.linear(try Self.kernels.run(Self.kernels.halationSource, image.extent, [halationLight] + exposure))
        let e = Fixtures.linear(try Self.kernels.estimatedHalationSource(of: image, (energy, highlights), exposure: exposure))
        let lamp = try #require(scene.regions.first { $0.name.hasPrefix("lamp r8") })
        var (worst, flagged, estimateWins) = (0.0, 0, 0)
        for y in lamp.y {
            for x in lamp.x {
                let i = (scene.height - 1 - y) * scene.width + x
                let share = map.sampled(atPixelX: x, y: y).w
                let expected = Halation.lowerBoundSource(measured: m[i], estimated: e[i], lowerBoundShare: share)
                worst = max(worst, Self.relativeError(combined[i], expected))
                if share > 0.999 {
                    flagged += 1
                    #expect(simd_reduce_max(simd_abs(combined[i] - simd_max(m[i], e[i]))) <= 1e-5 * max(m[i].max(), e[i].max()))
                    if e[i].max() > m[i].max() { estimateWins += 1 }
                }
            }
        }
        var negative = Negative(image: image, contract: .sceneReferred, clipLevel: Self.clip)
        negative = negative.withHighlightEnergy(map)
        let report = try #require(try EmulsionTestCase.sharedRenderer.highlightEnergyReport(for: negative, adjustments: look))
        let total = report.measured + report.lowerBoundUsingMeasurement + report.lowerBoundUsingEstimate + report.unmatched
        print(
            String(
                format: "MEASURED lower bound: %d flagged lamp pixels (estimate larger at %d), relative error %.1e; report measured %.3f,"
                    + " lower bound via measurement %.3f, via estimate %.3f, unmatched %.3f, max %.2f stops", flagged, estimateWins, worst,
                report.measured, report.lowerBoundUsingMeasurement, report.lowerBoundUsingEstimate, report.unmatched, report.maxStops))
        #expect(flagged > 100 && worst < 1e-5)
        #expect(abs(total - 1) < 1e-9)
        #expect(report.lowerBoundUsingMeasurement + report.lowerBoundUsingEstimate > 0)
    }

    /// The report judges the estimate by the surround the render reads, not one taken from its own reduced pixels
    /// (MOV-190): a lit surround takes the boost, and so the estimate's win over a lower bound, away.
    @Test func reportReadsTheAttachedSurround() throws {
        let scene = HighlightTruthScenes.nightLamps()
        let capture = scene.capture(darkFrameStops: 6, addsNoise: false)
        let image = Self.image(capture.main, width: scene.width, height: scene.height, space: Fixtures.linearSRGB)
        var look = CuratedLooks.nightGlow
        look.highlightEnergyStops = 10
        let light = try Self.kernels.clippedLight(of: image, clipLevel: Self.clip)
        func estimateShare(litSurround: Double) throws -> Double {
            let surround = CIImage(color: CIColor(red: 0, green: litSurround, blue: 0)).cropped(to: image.extent)
            let negative = Negative(image: image, contract: .sceneReferred, clipLevel: Self.clip)
                .with(image: image, clippedHighlights: ClippedHighlights(light: light, surround: surround))
                .withHighlightEnergy(capture.map)
            let report = try EmulsionTestCase.sharedRenderer.highlightEnergyReport(for: negative, adjustments: look)
            return try #require(report).lowerBoundUsingEstimate
        }
        let (dark, lit) = (try estimateShare(litSurround: 0), try estimateShare(litSurround: 1))
        #expect(dark > 0 && lit < dark, "estimate's share \(dark) on a dark surround, \(lit) on a lit one")
    }
}
