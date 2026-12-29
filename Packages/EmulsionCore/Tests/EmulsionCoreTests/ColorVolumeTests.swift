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
    /// Once around the circle and on past red, so the step across red has neighbours on both sides.
    static let hueRamps: Ramps = samples(stops, count: 41).flatMap { stops in
        saturations.dropFirst().map { saturation in
            (0...(384 + Banding.neighbourhood)).map { light(hue: Double($0 % 384) / 64, saturation: saturation, stops: stops) }
        }
    }

    /// `ramps` printed with `adjustments`, as display-encoded P3.
    static func printed(_ ramps: Ramps, _ adjustments: Adjustments) throws -> Ramps {
        let width = ramps[0].count
        let scene = Fixtures.image(width: width, height: ramps.count, space: SceneFixtures.linearP3) { x, y in SIMD3<Float>(ramps[y][x]) }
        let pixels = Fixtures.encodedFloats(try EmulsionTestCase.render(scene, adjustments), space: Renderer.outputSpace)
        try #require(pixels.allSatisfy { ($0.x + $0.y + $0.z).isFinite }, "the print has values that aren't numbers")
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
    static let tungsten800 = Edit(
        testDescription: "Tungsten 800",
        adjustments: RegressionCase.adjust(CuratedLooks.tungsten800) { ($0.grain, $0.halation) = (0, 0) })

    /// Retention starts in midtones on a stock rated up, where timed saturated light stepped by ΔE00 4 before the timing
    /// left it (`FilmModel.retentionTimingSaturation`).
    static let ratedAndTimed = FilmStockChoice.allCases.map { stock in
        Edit(
            testDescription: "\(stock) rated +2, cool, magenta, color +1",
            adjustments: RegressionCase.adjust { ($0.stock, $0.ratingStops, $0.warmth, $0.tint, $0.color) = (stock, 2, -1, 1, 1) })
    }

    // MARK: Exposure

    /// Along every exposure ramp, brighter light never prints darker, no step bands, and the top reaches the print's white.
    @Test(arguments: edits + [tungsten800] + ratedAndTimed)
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

    /// The steps that stand out along `ramps`, split by whether the set of layers clamped at zero exposure changes there.
    static func steps(along ramps: Ramps, _ adjustments: Adjustments) throws -> (smooth: [Banding.Band], atClamp: [Banding.Band]) {
        let sensitivity = adjustments.model.sensitivity
        var found: (smooth: [Banding.Band], atClamp: [Banding.Band]) = ([], [])
        for (scene, print) in zip(ramps, try printed(ramps, adjustments)) {
            for step in Banding.Profile(print).standoutSteps {
                let first = max(0, step.index - Banding.neighbourhood)
                let last = min(scene.count - 1, step.index + 1 + Banding.neighbourhood)
                let clampedLayers = scene[first...last].map { light in
                    sensitivity * FilmModel.saturated(light, adjustments.printSaturation) .<= FilmModel.layerExposureFloor
                }
                if clampedLayers.allSatisfy({ $0 == clampedLayers[0] }) { found.smooth.append(step) } else { found.atClamp.append(step) }
            }
        }
        return found
    }

    /// The largest step at the clamp today, with a margin: measured ΔE00 15.0, and 19.5 on Tungsten 800.
    static let largestClampedStep = 21.0

    /// Small changes of saturation or hue make small changes in the print, except where a nearly pure color drives a layer's
    /// exposure below zero (docs/ENGINE.md, "Retention fade", open defects).
    @Test(arguments: edits + [tungsten800] + ratedAndTimed)
    func saturationAndHueChangeThePrintSmoothly(_ edit: Edit) throws {
        for (axis, ramps) in [("saturation", Self.saturationRamps), ("hue", Self.hueRamps)] {
            let steps = try Self.steps(along: ramps, edit.adjustments)
            #expect(steps.smooth.isEmpty, "\(axis): \(steps.smooth)")
            let largest = steps.atClamp.map(\.deltaE).max() ?? 0
            #expect(largest < Self.largestClampedStep, "\(axis)")
            withKnownIssue("MOV-99: a layer clamped at zero exposure leaves a step") {
                #expect(largest == 0, "\(axis): \(steps.atClamp.count) steps")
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

    static let bundled = FilmStockChoice.allCases.map { choice in
        Edit(testDescription: "\(choice)", adjustments: RegressionCase.adjust { $0.stock = choice })
    }

    /// Printer lights change a neutral's print by the ratio they change the film's own print by, at every brightness, on
    /// print film, photo paper and a slide.
    @Test(arguments: timings)
    func brightNeutralsKeepTheirPrintTiming(_ edit: Edit) throws {
        var models = Self.bundled.map { ($0.testDescription, $0.adjustments.model) }
        models.append(("photo paper", try SyntheticPaper.model(surface: SyntheticPaper.glossySurface)))
        models.append(("slide", try SyntheticSlide.model()))
        let lights = edit.adjustments.printerLights
        for (name, model) in models {
            let worst = Self.samples(Self.stops, count: 321).map { stops in
                let gray = SIMD3(repeating: 0.18 * pow(2, stops))
                func film(_ lights: SIMD3<Double>) -> SIMD3<Double> {
                    model.system(logExposure: model.layerLogExposure(gray), lights: lights)
                }
                let expected = model.render(gray) * film(lights) / film(.zero)
                return ColorDifference.deltaE2000(displayP3: Self.encoded(expected), Self.encoded(model.render(gray, lights: lights)))
            }.max()
            #expect(try #require(worst) < 0.001, "\(name)")
        }
    }
}
