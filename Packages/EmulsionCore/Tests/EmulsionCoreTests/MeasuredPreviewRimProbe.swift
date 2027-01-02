import CoreImage
import EmulsionFixtures
import Foundation
import Testing
import simd

@testable import EmulsionCore

/// Night Glow's rim in a 1024 px editor preview against the 2048 px render averaged 2×2 down to the preview's grid
/// (nightLamps × 4 as synthetic DNGs, as shot and 3200 K tint 10), per lamp, in scale-robust measures: the radial
/// profile of the added red against distance from the lamp's edge in mm on the film (0.025 mm bins to 0.5 mm), its
/// peak, its integral over 0–0.5 mm (red × mm²) and its half-width, at each stage: the glow image
/// (`Kernels.halationGlow`), the red layer's exposure less the scene's (E′ − E ∝ glow − E), the print in linear light
/// and in Display P3 codes (render less the same at halation 0). For the measured map, the estimate and plain halation,
/// so a gap specific to the map shows against the film stack's own preview behavior. Printed, not asserted (MOV-158);
/// opt-in (`EMULSION_HALATION_PROBE`, about two minutes). Measured (30 Nov): every stage agrees within 2.3% per lamp on
/// all three paths up to the film kernels; local tone (Night Glow's highlights and shadows) then takes the 16 px tube's
/// rim peak 12% under in linear light as shot, and the estimate's own source puts the r20 lamp 7.6% under at 3200 K.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["EMULSION_HALATION_PROBE"] != nil))
struct MeasuredPreviewRimProbe {
    struct Profile {
        let peak: Double
        let integral: Double
        let halfWidth: Double
    }

    static let binMillimetres = 0.025
    static let reachMillimetres = 0.5
    static let previewEdge = 1024

    @Test func previewRimAgainstTheExport() throws {
        let developer = EmulsionTestCase.sharedRenderer.developer
        let scene = HighlightTruthScenes.nightLamps().upsampled(by: 4)
        let main = HighlightMeasurementFileTests.dng(scene, .linearRGB, stops: 0)
        let darkFrames = [5.0, 10].map {
            DarkFrame(data: HighlightMeasurementFileTests.dng(scene, .bayerRGGB, stops: $0), exposureStops: $0)
        }
        let map = try #require(try developer.measureHighlights(main: main, darkFrames: darkFrames)).map
        let renderer = EmulsionTestCase.sharedRenderer
        let fullDecoder = try #require(try developer.rawDecoder(main))
        let anchor = fullDecoder.exposureAnchorStops
        let edge = CGFloat(Self.previewEdge)
        let previewDecoder = try #require(try developer.rawDecoder(main, maxDimension: edge, exposureAnchorStops: anchor))
        let sampleDecoder = try #require(
            try developer.rawDecoder(main, maxDimension: WhiteBalanceSample.longEdge, exposureAnchorStops: anchor))
        let asShotSample = try sampleDecoder.whiteBalanceSample(nil)
        var glowLook = CuratedLooks.nightGlow
        glowLook.grain = 0
        var plainLook = glowLook
        plainLook.highlightEnergyStops = 0
        var lines = ["MOV-158 preview rim, nightLamps×4, Night Glow: preview (1024 px) vs full (2048 px averaged 2×2) per lamp;"]
        lines.append(
            String(
                format: "  look: halation %.2f, highlights %.2f, shadows %.2f, scan toning %.2f, energy stops %.2f", glowLook.halation,
                glowLook.highlights, glowLook.shadows, glowLook.scanToning, glowLook.highlightEnergyStops))
        lines.append("  peak | integral 0–0.5 mm | half-width mm, preview vs full (change)")
        for (name, balance) in [MeasuredWhiteBalanceTests.balances[0], MeasuredWhiteBalanceTests.balances[2]] {
            let transform = try WhiteBalanceTransform(from: asShotSample, to: try sampleDecoder.whiteBalanceSample(balance))
            let developed = try fullDecoder.negative(whiteBalance: balance)
            let light = try #require(try renderer.measureClippedLight(of: developed))
            let previewed = try renderer.preview(try previewDecoder.negative(whiteBalance: balance), longestEdge: edge, clippedLight: light)
            let paths: [(String, Negative, Negative, Adjustments)] = [
                (
                    "measured", developed.withHighlightEnergy(map, whiteBalanceTransform: transform),
                    previewed.withHighlightEnergy(map, whiteBalanceTransform: transform), glowLook
                ),
                ("estimate", developed, previewed, glowLook),
                ("plain", developed, previewed, plainLook),
            ]
            for (path, full, preview, look) in paths {
                let fullStages = try Self.stages(full, look, scene: scene)
                let previewStages = try Self.stages(preview, look, scene: scene)
                for (stage, fullValues) in fullStages {
                    let previewValues = try #require(previewStages.first { $0.name == stage }?.values)
                    let downscaled = Self.averaged(fullValues, width: scene.width, height: scene.height)
                    for region in scene.regions {
                        let p = Self.profile(previewValues, width: scene.width / 2, scale: 2, region: region, scene: scene)
                        let f = Self.profile(downscaled, width: scene.width / 2, scale: 2, region: region, scene: scene)
                        lines.append("  \(name) \(path) \(stage) \(region.name): " + Self.compare(p, f))
                    }
                }
            }
        }
        print(lines.joined(separator: "\n"))
    }

    static func compare(_ p: Profile, _ f: Profile) -> String {
        func change(_ a: Double, _ b: Double) -> String { String(format: "%+.1f%%", 100 * (a / b - 1)) }
        let peak = String(format: "peak %.4g vs %.4g (%@)", p.peak, f.peak, change(p.peak, f.peak))
        let integral = String(format: "integral %.4g vs %.4g (%@)", p.integral, f.integral, change(p.integral, f.integral))
        let width = String(format: "half-width %.3f vs %.3f", p.halfWidth, f.halfWidth)
        return [peak, integral, width].joined(separator: " | ")
    }

    /// The red values per pixel (top row first) of each stage for `negative` under `look`.
    static func stages(_ negative: Negative, _ look: Adjustments, scene: HighlightTruthScenes.Scene) throws -> [(
        name: String, values: [Double]
    )] {
        let renderer = EmulsionTestCase.sharedRenderer
        let a = look.clamped()
        var plain = a
        plain.halation = 0
        let glowImage = try glow(negative, a)
        let width = Int(negative.image.extent.width)
        let glowRed = topRowFirst(Fixtures.encodedFloats(glowImage, space: SceneFixtures.linearP3), width: width).map(\.x)
        let exposure = try layerExposureRed(negative, a)
        let layer = zip(glowRed, exposure).map { $0 - $1 }
        let printed = try renderer.render(negative, a)
        let printedPlain = try renderer.render(negative, plain)
        let linear = zip(try Kernels.floats(printed), try Kernels.floats(printedPlain)).map { Double($0 - $1) }
        let linearRed = stride(from: 0, to: linear.count, by: 4).map { linear[$0] }
        let codes = zip(EmulsionTestCase.codes(printed), EmulsionTestCase.codes(printedPlain)).map { $0.x - $1.x }
        let codesTop = topRowFirst(codes.map { SIMD3(repeating: $0) }, width: width).map(\.x)
        let film = try Kernels.floats(renderer.filmPrint(negative, glow: glowImage, a))
        let filmPlain = try Kernels.floats(renderer.filmPrint(negative, glow: nil, a))
        let filmRed = stride(from: 0, to: film.count, by: 4).map { Double(film[$0] - filmPlain[$0]) }
        return [
            ("glow", glowRed), ("layer glow−E", layer), ("film kernels linear", filmRed), ("print linear", linearRed),
            ("print codes", codesTop),
        ]
    }

    /// The glow the render makes for `negative` under clamped `a` (as `Renderer.renderFilm`).
    static func glow(_ negative: Negative, _ a: Adjustments) throws -> CIImage {
        let renderer = EmulsionTestCase.sharedRenderer
        let measured = try renderer.measuredHighlights(of: negative, a)
        let scene = try renderer.exposedScene(negative, a)
        var estimate: (energy: SIMD4<Double>, highlights: ClippedHighlights)?
        if a.usesClippedHighlightEstimate, measured?.map.hasLowerBounds ?? true, let clip = negative.clipLevel,
            let energy = Halation.highlightEnergy(stops: a.highlightEnergyStops, clipLevel: clip)
        {
            let source = measured?.clippedScene ?? negative.image
            let highlights =
                try negative.clippedHighlights ?? renderer.kernels.clippedHighlights(of: source, clipLevel: clip, light: measured?.light)
            estimate = (energy, highlights)
        }
        return try renderer.kernels.halationGlow(
            of: scene, model: a.model, saturation: a.printSaturation, estimate: estimate, measured: measured)
    }

    /// The red layer's exposure E of the exposed scene, as the film kernels compute it (`HalationTests.layerExposure`).
    static func layerExposureRed(_ negative: Negative, _ a: Adjustments) throws -> [Double] {
        let scene = try EmulsionTestCase.sharedRenderer.exposedScene(negative, a)
        let gain: Double = pow(2, a.exposure + a.ratingStops)
        let model = a.model
        let lights = topRowFirst(Fixtures.encodedFloats(scene, space: SceneFixtures.linearP3), width: Int(scene.extent.width))
        return lights.map { light in
            let exposure: SIMD3<Double> = model.sensitivity * FilmModel.saturated(light * gain, a.printSaturation)
            return max(exposure.x, 0)
        }
    }

    /// Fixtures' readback (bottom row first) in `Kernels.floats`' order, top row first.
    static func topRowFirst(_ values: [SIMD3<Double>], width: Int) -> [SIMD3<Double>] {
        let height = values.count / width
        return (0..<height).flatMap { row in values[(height - 1 - row) * width..<(height - row) * width] }
    }

    /// `values` (width × height, top row first) averaged over 2 × 2 blocks.
    static func averaged(_ values: [Double], width: Int, height: Int) -> [Double] {
        let half = width / 2
        var result = [Double](repeating: 0, count: half * (height / 2))
        for y in 0..<height / 2 {
            for x in 0..<half {
                let top = values[2 * y * width + 2 * x] + values[2 * y * width + 2 * x + 1]
                let bottom = values[(2 * y + 1) * width + 2 * x] + values[(2 * y + 1) * width + 2 * x + 1]
                result[y * half + x] = (top + bottom) / 4
            }
        }
        return result
    }

    /// Distance (full-size pixels) from the edge of `region`'s light: a disc for lamps, else its rectangle; < 0 inside.
    static func distance(x: Double, y: Double, region: HighlightTruthScenes.Region) -> Double {
        let (x0, x1) = (Double(region.x.lowerBound), Double(region.x.upperBound))
        let (y0, y1) = (Double(region.y.lowerBound), Double(region.y.upperBound))
        if region.name.hasPrefix("lamp") {
            let radius = (x1 - x0) / 2
            return hypot(x - (x0 + x1) / 2, y - (y0 + y1) / 2) - radius
        }
        let dx = max(x0 - x, x - x1, 0)
        let dy = max(y0 - y, y - y1, 0)
        let outside = hypot(dx, dy)
        return outside > 0 ? outside : -1
    }

    /// The radial profile of `values` (a grid `width` wide whose pixels are `scale` full-size pixels) around `region`.
    static func profile(
        _ values: [Double], width: Int, scale: Int, region: HighlightTruthScenes.Region, scene: HighlightTruthScenes.Scene
    ) -> Profile {
        let millimetres = Halation.millimetresPerPixel(longEdge: Double(max(scene.width, scene.height)))
        let reach = Int((reachMillimetres / millimetres).rounded(.up)) + 2
        let binCount = Int((reachMillimetres / binMillimetres).rounded())
        var sums = [Double](repeating: 0, count: binCount)
        var counts = [Double](repeating: 0, count: binCount)
        var integral = 0.0
        let s = Double(scale)
        let area = s * millimetres * s * millimetres
        let height = values.count / width
        let xs = max((region.x.lowerBound - reach) / scale, 0)..<min((region.x.upperBound + reach) / scale, width)
        let ys = max((region.y.lowerBound - reach) / scale, 0)..<min((region.y.upperBound + reach) / scale, height)
        for gy in ys {
            for gx in xs {
                let d = distance(x: (Double(gx) + 0.5) * s, y: (Double(gy) + 0.5) * s, region: region) * millimetres
                guard d >= 0, d < reachMillimetres else { continue }
                let value = values[gy * width + gx]
                let bin = min(Int(d / binMillimetres), binCount - 1)
                sums[bin] += value
                counts[bin] += 1
                integral += value * area
            }
        }
        let means = zip(sums, counts).map { $1 > 0 ? $0 / $1 : 0 }
        let peakBin = means.indices.max { means[$0] < means[$1] } ?? 0
        let peak = means[peakBin]
        var halfWidth = reachMillimetres
        for bin in (peakBin + 1)..<binCount where means[bin] < peak / 2 {
            let previous = means[bin - 1]
            let t = (previous - peak / 2) / max(previous - means[bin], 1e-12)
            halfWidth = (Double(bin) - 0.5 + t) * binMillimetres
            break
        }
        return Profile(peak: peak, integral: integral, halfWidth: halfWidth)
    }
}
