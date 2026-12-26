import EmulsionFixtures
import Foundation
import Testing
import simd

@testable import EmulsionCore

/// The film process over a dense exposure × saturation × hue volume (MOV-99): from −8 to +12 stops, gray to the edge
/// of P3, all the way around the hue circle. Grain and halation are off, so every pixel is a point sample.
struct ColorVolumeTests {
    // MARK: The volume

    /// Linear P3 light at mid-gray exposure raised by `stops`: its brightest channel is 0.18·2^stops, `hue` runs 0..<6
    /// from red through green (2) and blue (4), and `saturation` 1 leaves its weakest channel at 0.
    static func light(hue: Double, saturation: Double, stops: Double) -> SIMD3<Double> {
        let pure = simd_clamp(SIMD3(abs(hue - 3) - 1, 2 - abs(hue - 2), 2 - abs(hue - 4)), .zero, .one)
        return (SIMD3(repeating: 1 - saturation) + pure * saturation) * 0.18 * pow(2, stops)
    }

    static let hues = (0..<24).map { Double($0) / 4 }
    static let saturations = [0, 0.25, 0.5, 0.75, 0.9, 1]
    static let stops = -8.0...12.0

    /// `count` values evenly spaced over `range`, both ends included.
    static func samples(_ range: ClosedRange<Double>, count: Int) -> [Double] {
        (0..<count).map { range.lowerBound + (range.upperBound - range.lowerBound) * Double($0) / Double(count - 1) }
    }

    /// Lines of light through the volume, all of one length.
    typealias Ramps = [[SIMD3<Double>]]

    /// 1/16 stop a sample.
    static let exposureRamps: Ramps = saturations.flatMap { saturation in
        hues.map { hue in samples(stops, count: 321).map { light(hue: hue, saturation: saturation, stops: $0) } }
    }
    static let saturationRamps: Ramps = samples(stops, count: 41).flatMap { stops in
        hues.map { hue in samples(0...1, count: 65).map { light(hue: hue, saturation: $0, stops: stops) } }
    }
    static let hueRamps: Ramps = samples(stops, count: 41).flatMap { stops in
        saturations.dropFirst().map { saturation in
            (0..<384).map { light(hue: Double($0) / 64, saturation: saturation, stops: stops) }
        }
    }

    /// `ramps` printed with `adjustments`, as display-encoded P3.
    static func printed(_ ramps: Ramps, _ adjustments: Adjustments) throws -> Ramps {
        let width = ramps[0].count
        let scene = Fixtures.image(width: width, height: ramps.count, space: SceneFixtures.linearP3) { x, y in SIMD3<Float>(ramps[y][x]) }
        let pixels = Fixtures.encodedFloats(try EmulsionTestCase.render(scene, adjustments), space: Renderer.outputSpace)
        return ramps.indices.map { Array(pixels[($0 * width)..<(($0 + 1) * width)]) }
    }

    // MARK: Edits

    struct Edit: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let adjustments: Adjustments
    }

    static let timings = [
        Edit(testDescription: "warm", adjustments: RegressionCase.adjust { $0.warmth = 1 }),
        Edit(testDescription: "cool", adjustments: RegressionCase.adjust { $0.warmth = -1 }),
        Edit(testDescription: "magenta", adjustments: RegressionCase.adjust { $0.tint = 1 }),
        Edit(testDescription: "green", adjustments: RegressionCase.adjust { $0.tint = -1 }),
    ]
    static let edits =
        timings + [
            Edit(testDescription: "neutral", adjustments: .neutral),
            Edit(testDescription: "tungsten", adjustments: RegressionCase.adjust { $0.stock = .tungsten }),
            Edit(testDescription: "color +1", adjustments: RegressionCase.adjust { $0.color = 1 }),
        ]
    static let tungsten800: Edit = {
        var look = CuratedLooks.tungsten800
        (look.grain, look.halation) = (0, 0)
        return Edit(testDescription: "Tungsten 800", adjustments: look)
    }()

    // MARK: Exposure

    /// Along every exposure ramp, brighter light never prints darker, no step bands, and the top reaches the print's white.
    @Test(arguments: edits + [tungsten800])
    func brighterLightPrintsBrighterUpToWhite(_ edit: Edit) throws {
        for (i, ramp) in try Self.printed(Self.exposureRamps, edit.adjustments).enumerated() {
            let place = "hue \(Self.hues[i % Self.hues.count]), saturation \(Self.saturations[i / Self.hues.count])"
            let profile = Banding.Profile(ramp)
            #expect(profile.bands.isEmpty, "\(place): \(profile.bands)")
            let drop = profile.lightnessChanges.min() ?? 0
            #expect(drop > -RetentionFadeTests.largestLightnessDropPerStep, "\(place): lightness falls by \(drop) in one step")
            let top = ColorDifference.lab(fromDisplayP3: try #require(ramp.last))
            #expect(top.x > 95 && hypot(top.y, top.z) < 10, "\(place) at +12 stops: \(top)")
        }
    }

    // MARK: Saturation and hue

    /// A layer that gets less than this share of the brightest layer's exposure counts as unexposed.
    static let exposedShare = 0.01

    /// Steps along `ramps` that stand out from their neighbours, split by whether every layer is exposed around them.
    /// Lightness may fall along these axes, so unlike `Banding.bands` a fold is not a defect.
    static func bands(along ramps: Ramps, _ adjustments: Adjustments) throws -> (exposed: [String], clamped: [String]) {
        let sensitivity = adjustments.model.sensitivity
        var found: (exposed: [String], clamped: [String]) = ([], [])
        for (scene, print) in zip(ramps, try printed(ramps, adjustments)) {
            let profile = Banding.Profile(print)
            for (i, (step, ratio)) in zip(profile.steps, profile.ratios).enumerated()
            where step > Banding.minimumVisibleStep && ratio > Banding.neighbourRatio {
                let window = scene[max(0, i - Banding.neighbourhood)...min(scene.count - 1, i + Banding.neighbourhood + 1)]
                let isExposed = window.allSatisfy { light in
                    let layers = sensitivity * FilmModel.saturated(light, adjustments.printSaturation)
                    return layers.min() > exposedShare * layers.max()
                }
                let band = String(format: "ΔE00 %.1f, %.1f× neighbours, at \(scene[i])", step, ratio)
                if isExposed { found.exposed.append(band) } else { found.clamped.append(band) }
            }
        }
        return found
    }

    /// Small changes of saturation or hue make small changes in the print wherever all three layers are exposed. Near the
    /// edge of P3 the sensitivity matrix's negative terms drive a layer below zero, where it is clamped to
    /// `layerExposureFloor`: every visible step found sits there, mostly from +5 to +8.5 stops, up to ΔE00 19 (MOV-99).
    @Test(arguments: edits + [tungsten800])
    func saturationAndHueChangeThePrintSmoothly(_ edit: Edit) throws {
        for (axis, ramps) in [("saturation", Self.saturationRamps), ("hue", Self.hueRamps)] {
            let bands = try Self.bands(along: ramps, edit.adjustments)
            #expect(bands.exposed.isEmpty, "\(axis): \(bands.exposed)")
            withKnownIssue("MOV-99: a layer clamped at zero exposure leaves a step") {
                let count = bands.clamped.count
                #expect(count == 0, "\(axis): first \(bands.clamped.first ?? "")")
            }
        }
    }

    // MARK: Mirror

    /// The kernel follows the Swift mirror, gamut fit included, over the whole volume (0.6 codes, as `FilmModelTests`).
    @Test(arguments: edits)
    func kernelMatchesItsMirror(_ edit: Edit) throws {
        let adjustments = edit.adjustments
        let everyQuarterStop = Self.exposureRamps.map { ramp in stride(from: 0, to: ramp.count, by: 4).map { ramp[$0] } }
        var worst = (codes: 0.0, light: SIMD3<Double>.zero)
        for (scene, print) in zip(everyQuarterStop, try Self.printed(everyQuarterStop, adjustments)) {
            for (light, gpu) in zip(scene, print) {
                let mirror = Self.encoded(
                    adjustments.model.render(light, lights: adjustments.printerLights, saturation: adjustments.printSaturation))
                let codes = simd_abs(gpu - mirror).max() * 255
                if codes > worst.codes { worst = (codes, light) }
            }
        }
        #expect(worst.codes < 0.6, "\(worst.codes) codes at \(worst.light)")
    }

    /// Display-linear P3 through the gamut fit, display-encoded.
    static func encoded(_ print: SIMD3<Double>) -> SIMD3<Double> {
        let fitted = simd_clamp(OutputGamut.fitP3(print), .zero, .one)
        return SIMD3(Fixtures.encode(fitted.x), Fixtures.encode(fitted.y), Fixtures.encode(fitted.z))
    }

    // MARK: Print timing

    /// Printer lights should color a bright neutral as the film's own print does. Highlight chroma retention keeps only the
    /// green channel of the timed neutral, so above +1.5 stops part of the timing is lost: at worst ΔE00 1.5 to 1.8, near
    /// +3.3 stops (MOV-99).
    @Test(arguments: timings, [FilmStockChoice.standard, .tungsten])
    func brightNeutralsKeepTheirPrintTiming(_ edit: Edit, _ stock: FilmStockChoice) {
        var adjustments = edit.adjustments
        adjustments.stock = stock
        let (model, lights) = (adjustments.model, adjustments.printerLights)
        func timingLost(at stops: Double) -> Double {
            let gray = SIMD3(repeating: 0.18 * pow(2, stops))
            let film = model.system(logExposure: model.layerLogExposure(gray), lights: lights)
            return ColorDifference.deltaE2000(displayP3: Self.encoded(film), Self.encoded(model.render(gray, lights: lights)))
        }
        let ramp = Self.samples(Self.stops, count: 321)
        let onset = FilmModel.retentionOnsetStops.lowerBound
        #expect(ramp.filter { $0 <= onset }.allSatisfy { timingLost(at: $0) == 0 })
        withKnownIssue("MOV-99: retention undoes print timing on bright neutrals") {
            let worst = ramp.map(timingLost).max() ?? 0
            #expect(worst < 0.05, "ΔE00 \(worst) of the timing is lost")
        }
    }
}
