import CoreImage
import EmulsionFixtures
import Foundation
import Testing
import simd

@testable import EmulsionCore

/// Black-and-white film (`FilmStock.Monochrome`, MOV-222). Not checked against real film.
struct MonochromeFilmTests {
    private static let renderer = EmulsionTestCase.sharedRenderer
    private static let gray = 0.18

    // MARK: Film model

    /// Linear P3 scene light and the print's reflectance at ISO range 90, computed in Python from MOV-222's equations.
    @Test(arguments: [
        (SIMD3(0.18, 0.18, 0.18), 0.17), (SIMD3(0.256, 0.348, 0.637), 0.6649112), (SIMD3(0.351, 0.246, 0.197), 0.2999346),
        (SIMD3(0.5, 0, 0), 0.0450512), (SIMD3(0, 0.5, 0), 0.2167037), (SIMD3(0, 0, 0.5), 0.2268738),
        (SIMD3(-0.0407, 0.1506, 0.3498), 0.2098206), (SIMD3(-1, 0, 0), 0.0113101),
    ])
    func printsTheReferenceValues(_ scene: SIMD3<Double>, _ expected: Double) throws {
        let print = try MonochromeFixture.model().render(scene)
        #expect(simd_abs(print - expected).max() < 1e-6)
    }

    /// ISO range, and the reflectance two stops under and over mid-gray (Python, as above).
    @Test(arguments: [
        (160.0, 0.0458517, 0.5946125), (110, 0.0283925, 0.7744659), (90, 0.0216706, 0.8617156), (50, 0.0116391, 0.9884272),
    ])
    func aHarderGradeSpreadsTheTones(_ isoRange: Double, _ dark: Double, _ light: Double) throws {
        let model = try MonochromeFixture.model(isoRange: isoRange)
        #expect(abs(model.render(SIMD3(repeating: Self.gray)).x - model.middleGrayOut) < 1e-6)
        #expect(abs(model.render(SIMD3(repeating: Self.gray / 4)).x - dark) < 1e-6)
        #expect(abs(model.render(SIMD3(repeating: Self.gray * 4)).x - light) < 1e-6)
    }

    /// ISO 6846: R/100 is the log exposure between 0.04 above the paper and 90% of its density range.
    @Test(arguments: [50.0, 90, 160])
    func paperHasItsISORange(_ isoRange: Double) throws {
        let film = MonochromeFixture.film(isoRange: isoRange)
        let model = try MonochromeFixture.model(isoRange: isoRange)
        func logExposure(density: Double) -> Double {
            var (low, high) = (-10.0, 10.0)
            for _ in 0..<80 {
                let middle = (low + high) / 2
                if model.printDensity(SIMD3(repeating: middle)).x < density { low = middle } else { high = middle }
            }
            return low
        }
        let range = logExposure(density: 0.9 * film.paper.densityRange) - logExposure(density: 0.04)
        #expect(abs(range - isoRange / 100) < 1e-9)
    }

    @Test(arguments: [50.0, 90, 160])
    func neutralsRiseFromTenStopsUnderToSixOver(_ isoRange: Double) throws {
        let model = try MonochromeFixture.model(isoRange: isoRange)
        let stops = Array(stride(from: -10.0, through: 6, by: 0.25))
        let swift = stops.map { model.render(SIMD3(repeating: Self.gray * pow(2, $0))).x }
        for (darker, lighter) in zip(swift, swift.dropFirst()) { #expect(lighter > darker) }
        let wedge = Fixtures.row(stops.map { SIMD3(repeating: Float(Self.gray * pow(2, $0))) }, space: Fixtures.linearSRGB)
        let gpu = Fixtures.linear(try Self.print(wedge, on: model)).map(\.x)
        for (darker, lighter) in zip(gpu, gpu.dropFirst()) { #expect(lighter >= darker) }
    }

    /// The print makes up for the rating at mid-gray, as in color.
    @Test(arguments: [-1.0, 1])
    func aRatingKeepsMidGray(_ stops: Double) throws {
        let model = try MonochromeFixture.model()
        let rated = model.render(
            SIMD3(repeating: Self.gray * pow(2, stops)), glow: .zero, layerReturn: .zero, rating: model.ratingPrinterLights(stops: stops))
        #expect(simd_abs(rated - model.middleGrayOut).max() < 1e-6)
    }

    // MARK: Kernels

    @Test(arguments: [50.0, 90, 160])
    func gpuMatchesSwift(_ isoRange: Double) throws {
        let model = try MonochromeFixture.model(isoRange: isoRange)
        var a = Adjustments.neutral
        a.exposure = 0.5
        a.ratingStops = 1
        let rating = model.ratingPrinterLights(stops: 1)
        let scenes = PrintStageChecks.scenes + [[0.5, 0, 0], [0, 0.5, 0], [0, 0, 0.5], [-0.0407, 0.1506, 0.3498], [-1, 0, 0]]
        // Through the engine's own matrix: Core Image's moves pure P3 primaries by up to 3e-5 of the print.
        let working = scenes.map { SIMD3<Float>(InputColorSpace.displayP3.toWorking * SIMD3<Double>($0)) }
        for (edit, stops, rated) in [(Adjustments.neutral, 0, SIMD3<Double>.zero), (a, 1.5, rating)] {
            let gpu = Fixtures.linear(try Self.print(Fixtures.row(working, space: Fixtures.linearSRGB), on: model, edit))
            for (scene, shown) in zip(scenes, gpu) {
                let swift = model.render(SIMD3<Double>(scene) * pow(2, stops), glow: .zero, layerReturn: .zero, rating: rated)
                #expect(simd_abs(shown - swift).max() < 1e-5, "\(scene): \(shown) vs \(swift)")
            }
        }
    }

    @Test func gpuHalationMatchesSwift() throws {
        let model = try MonochromeFixture.model()
        let (scenes, glow, returned) = (PrintStageChecks.scenes, 0.6, 0.05)
        var a = Adjustments.neutral
        a.exposure = 1
        let glows = Fixtures.row(scenes.map { _ in SIMD3(repeating: Float(glow)) }, space: Fixtures.linearSRGB)
        let gpu = Fixtures.linear(
            try Self.renderer.kernels.monochromePrint(
                Fixtures.row(scenes, space: SceneFixtures.linearP3), on: model, a, halation: (glows, returned)))
        for (scene, shown) in zip(scenes, gpu) {
            let swift = model.render(
                SIMD3<Double>(scene) * 2, glow: SIMD3(repeating: glow * 2), layerReturn: SIMD3(repeating: returned))
            #expect(simd_abs(shown - swift).max() < 1e-5)
        }
    }

    @Test func noHalationIsThePlainKernel() throws {
        let model = try MonochromeFixture.model()
        let scene = Fixtures.row(PrintStageChecks.scenes, space: SceneFixtures.linearP3)
        let glowing = try Self.renderer.kernels.monochromePrint(
            scene, on: model, .neutral, halation: (CIImage(color: .white), 0))
        for (with, without) in zip(Fixtures.linear(glowing), Fixtures.linear(try Self.print(scene, on: model))) {
            #expect(simd_abs(with - without).max() < 1e-6)
        }
    }

    // MARK: Whole renders

    @Test(arguments: MonochromeEdit.allCases, [InputContract.sceneReferred, .displayReferred])
    func everyRenderIsNeutral(_ edit: MonochromeEdit, _ contract: InputContract) throws {
        let negative = try Self.colorfulPhoto(contract, longEdge: edit == .previewGrain ? 4000 : nil)
        let model = try MonochromeFixture.model()
        let image = try Self.renderer.renderFilm(negative, edit.adjustments, model: model)
        let values = Fixtures.linear(image)
        #expect(values.allSatisfy { $0.x == $0.y && $0.y == $0.z })
        // Core Image's color conversion can round one channel a code away from the others.
        #expect(try Self.exportedCodes(image).allSatisfy { $0.max() - $0.min() <= 1 })
        let tones = values.map(\.x)
        #expect(try #require(tones.max()) - #require(tones.min()) > 0.3, "the picture is still there")
    }

    /// Each effect must act, or the neutral renders above prove nothing.
    @Test(arguments: MonochromeEdit.allCases.filter(\.changesThePicture))
    func effectsActInBlackAndWhite(_ edit: MonochromeEdit) throws {
        let negative = try Self.colorfulPhoto(.sceneReferred, longEdge: edit == .previewGrain ? 4000 : nil)
        let model = try MonochromeFixture.model()
        let changed = Fixtures.linear(try Self.renderer.renderFilm(negative, edit.adjustments, model: model))
        let plain = Fixtures.linear(try Self.renderer.renderFilm(negative, .neutral, model: model))
        #expect(zip(changed, plain).contains { abs($0.x - $1.x) > 1e-3 })
    }

    @Test func colorControlsDoNothing() throws {
        let negative = try Self.colorfulPhoto(.sceneReferred)
        let model = try MonochromeFixture.model()
        var plain = Adjustments.neutral
        plain.halation = 1
        var a = plain
        (a.warmth, a.tint, a.color, a.scanToning) = (1, -1, -1, 1)
        #expect(
            Fixtures.linear(try Self.renderer.renderFilm(negative, a, model: model))
                == Fixtures.linear(try Self.renderer.renderFilm(negative, plain, model: model)))
    }

    /// One preview rendered on color film, then in black and white: the kept glow is only reused for its own film.
    @Test func aKeptGlowBelongsToItsFilm() throws {
        let scene = SceneFixtures.disc(size: 200, radius: 10, light: [0, 0, 60])
        let preview = try Self.renderer.materialize(Negative(image: scene, contract: .sceneReferred))
        let model = try MonochromeFixture.model()
        var a = Adjustments.neutral
        a.halation = 1
        for _ in 0..<3 { _ = Fixtures.linear(try Self.renderer.renderFilm(preview, a, model: FilmLook.stock)) }
        #expect(
            Fixtures.linear(try Self.renderer.renderFilm(preview, a, model: model))
                == Fixtures.linear(try Self.renderer.renderFilm(preview.withoutGlowCache, a, model: model)))
    }

    /// Red halation would light only one layer; here the one layer gets it, from red and blue light alike.
    @Test func halationSpreadsAnyColorOfLight() throws {
        let model = try MonochromeFixture.model()
        var a = Adjustments.neutral
        a.halation = 1
        a.backing = .unbacked
        for light: SIMD3<Float> in [[60, 0, 0], [0, 0, 60]] {
            let disc = Negative(image: SceneFixtures.disc(size: 800, radius: 40, light: light), contract: .sceneReferred)
            let with = Fixtures.linear(try Self.renderer.renderFilm(disc, a, model: model))
            let without = Fixtures.linear(try Self.renderer.renderFilm(disc, .neutral, model: model))
            let beside = EmulsionTestCase.pixel(x: 443, y: 400, width: 800)
            #expect(with[beside].x > without[beside].x * 1.05)
        }
    }

    /// One layer has no layer shares: a leak adds its peak exposure from every side.
    @Test func aLightLeakExposesTheLayerAlikeFromEverySide() throws {
        let model = try MonochromeFixture.model()
        for side in 0..<3 {
            var field = SIMD3<Double>.zero
            field[side] = 0.5
            let light = LightLeak.light(field, for: model, amount: 0.7)
            #expect(abs(dot(model.sensitivity.rows[0], light) / (0.5 * LightLeak.peakExposure(amount: 0.7)) - 1) < 1e-12)
        }
    }

    /// The render lays the leak with this film's shares: color film's would make most leaks a fifth as strong.
    @Test func aRenderedLeakIsAsStrongAsItsMirror() throws {
        let model = try MonochromeFixture.model()
        let (width, height, amount, variation) = (160, 120, 0.8, 3)
        let measured = try LightLeakTests.leakLight(
            width: width, height: height, amount: amount, variation: variation, model: model)
        let records = LightLeak.records(variation: variation, aspect: 0.75)
        let peak = LightLeak.peakExposure(amount: amount)
        for (index, light) in measured.enumerated() {
            let u = SIMD2((Double(index % width) + 0.5) / Double(width), (Double(index / width) + 0.5) / Double(height))
            let point = LightLeak.framePoint(u, width: Double(width), height: Double(height))
            let field = LightLeak.field(at: point, records: records, variation: variation, peak: peak)
            let expected = LightLeak.light(field, for: model, amount: amount).x
            #expect(abs(light.x - expected) <= 2e-3 * (expected + 1e-3 * peak))
        }
        var a = Adjustments.neutral
        (a.lightLeak, a.lightLeakVariation) = (amount, variation)
        let black = SceneFixtures.flat(0, width: width, height: height)
        let leaked = try Self.renderer.kernels.lightLeaked(black, model: model, amount: amount, variation: variation)
        let shown = Fixtures.linear(try Self.print(black, on: model, a))
        let expected = Fixtures.linear(try Self.print(leaked, on: model))
        #expect(zip(shown, expected).allSatisfy { simd_abs($0 - $1).max() < 1e-3 })
        #expect(try #require(shown.map(\.x).max()) > 0.1, "the leak shows")
    }

    @Test func measuredHighlightsAndLabTuningsStayNeutral() throws {
        let (estimated, measured) = MeasuredCoreTests.negatives(HighlightTruthScenes.nightLamps())
        let model = try MonochromeFixture.model()
        let a = CuratedLooks.nightGlow
        var tuning = LabTuning.approved
        tuning.grain.colorHint = 1
        tuning.grain.strength *= 2
        tuning.halation.returnGainStops = 1
        let plain = Fixtures.linear(try Self.renderer.renderFilm(estimated, a, model: model))
        for (negative, tuning) in [(measured, LabTuning.approved), (estimated, tuning), (measured, tuning)] {
            let render = Fixtures.linear(try Self.renderer.renderFilm(negative, a, model: model, tuning: tuning))
            #expect(render.allSatisfy { $0.x == $0.y && $0.y == $0.z })
            #expect(render != plain)
        }
    }

    // MARK: Stock files

    @Test(arguments: FilmStockChoice.allCases)
    func bundledStocksAreInColor(_ choice: FilmStockChoice) throws {
        #expect(PrintMaterial.allCases.allSatisfy { !choice.model(on: $0).isMonochrome })
        let json = try #require(String(data: FilmStock.bundledDefault().encoded(), encoding: .utf8))
        #expect(!json.contains("monochrome"))
    }

    @Test func roundTripsThroughJSON() throws {
        let stock = try MonochromeFixture.stock()
        #expect(try FilmStock(data: stock.encoded()) == stock)
    }

    @Test func itHasNoNegativeToExportYet() throws {
        #expect(try !MonochromeFixture.model().exportsNegative)
        #expect(FilmLook.stock.exportsNegative)
    }

    @Test(arguments: InvalidMonochrome.allCases)
    func invalidFilmIsRejected(_ invalid: InvalidMonochrome) throws {
        var stock = try MonochromeFixture.stock()
        var film = try #require(stock.monochrome)
        invalid.spoil(&film)
        stock.monochrome = film
        FilmStockTests.expectRejection(of: stock, mentioning: invalid.rawValue)
    }

    @Test func aSecondMediumIsRejected() throws {
        var slide = try SyntheticSlide.stock()
        slide.monochrome = MonochromeFixture.film()
        FilmStockTests.expectRejection(of: slide, mentioning: "both a slide")
        var paper = try SyntheticPaper.stock(surface: SyntheticPaper.glossySurface)
        paper.monochrome = MonochromeFixture.film()
        FilmStockTests.expectRejection(of: paper, mentioning: "photo paper")
    }

    // MARK: Helpers

    private static func print(_ scene: CIImage, on model: FilmModel, _ a: Adjustments = .neutral) throws -> CIImage {
        try renderer.renderFilm(Negative(image: scene, contract: .sceneReferred), a, model: model)
    }

    /// Saturated and pale patches from dark to bright, as a scene or a finished photo.
    private static func colorfulPhoto(_ contract: InputContract, longEdge: CGFloat? = nil) throws -> Negative {
        let hues: [SIMD3<Float>] = [[1, 0.1, 0.05], [0.1, 0.9, 0.1], [0.05, 0.1, 1], [1, 0.8, 0.6], [0.6, 0.8, 1], [1, 1, 1]]
        let image = Fixtures.image(width: 96, height: 64, space: SceneFixtures.linearP3) { x, y in
            hues[x / 16] * (contract == .displayReferred ? Float(y + 1) / 64 : 0.18 * exp2(Float(y / 8) - 4))
        }
        guard contract == .displayReferred else {
            return Negative(image: image, contract: contract, photoLongEdge: longEdge)
        }
        let photo = try renderer.developer.sceneFromDisplay(image)
        return Negative(image: photo.image, contract: photo.contract, clipLevel: photo.clipLevel, photoLongEdge: longEdge)
    }

    /// The 8-bit Display P3 picture an export holds.
    private static func exportedCodes(_ image: CIImage) throws -> [SIMD3<UInt8>] {
        let bytes = try EmulsionTestCase.codes(renderer.cgImage(image))
        return stride(from: 0, to: bytes.count - 3, by: 4).map { SIMD3(bytes[$0], bytes[$0 + 1], bytes[$0 + 2]) }
    }
}

enum MonochromeEdit: CaseIterable {
    case plain, grain, previewGrain, halation, lightLeak, localTone, color, everything

    var changesThePicture: Bool { self != .plain && self != .color }

    var adjustments: Adjustments {
        var a = Adjustments.neutral
        switch self {
        case .plain: break
        case .grain, .previewGrain: a.grain = 1
        case .halation: (a.halation, a.backing) = (1, .unbacked)
        case .lightLeak: a.lightLeak = 0.8
        case .localTone: (a.highlights, a.shadows) = (1, 1)
        case .color: (a.warmth, a.tint, a.color, a.scanToning) = (1, 1, 1, 1)
        case .everything:
            (a.grain, a.halation, a.backing, a.lightLeak) = (0.5, 1, .unbacked, 0.5)
            (a.warmth, a.tint, a.color, a.scanToning) = (-1, 1, 1, 1)
            (a.highlights, a.shadows, a.exposure, a.ratingStops) = (0.5, 0.5, 0.5, 1)
            a.colorMixer[.red].saturation = 0.5
        }
        return a
    }
}

/// Raw values are words the rejection's reason must contain.
enum InvalidMonochrome: String, CaseIterable {
    case notFinite = "finite"
    case negativeWeight = "can't be negative"
    case weightsOverOne = "sum to 1"
    case zeroGamma = "gamma"
    case zeroToeWidth = "toe width"
    case zeroShoulderWidth = "shoulder width"
    case crossedBends = "above its toe"
    case fallingCurve = "must not fall"
    case zeroShape = "paper shape"
    case zeroISORange = "ISO range must be"
    case flatPaper = "density range"

    func spoil(_ film: inout FilmStock.Monochrome) {
        switch self {
        case .notFinite: film.paper.shape = .nan
        case .negativeWeight: film.weights = SIMD3(-0.1, 0.5, 0.6)
        case .weightsOverOne: film.weights.x += 0.01
        case .zeroGamma: film.gamma = 0
        case .zeroToeWidth: film.toeWidth = 0
        case .zeroShoulderWidth: film.shoulderWidth = 0
        case .crossedBends: film.shoulderExposure = film.toeExposure
        case .fallingCurve: film.toeWidth = 1.5
        case .zeroShape: film.paper.shape = 0
        case .zeroISORange: film.paper.isoRange = 0
        case .flatPaper: film.paper.densityRange = 0.04
        }
    }
}

/// MOV-222's first fit: T-MAX 400 in D-76 for 8 minutes (Kodak Alaris F-4043, Feb 2016) on Multigrade V RC paper (Ilford,
/// 2020), parameters only. The weights reproduce the film's spectral exposure within the fit's error, not a measurement.
enum MonochromeFixture {
    static func film(isoRange: Double = 90) -> FilmStock.Monochrome {
        FilmStock.Monochrome(
            weights: SIMD3(0.174, 0.408, 0.418), gamma: 0.7439, toeExposure: -0.7333, toeWidth: 0.4479, shoulderExposure: 2.2163,
            shoulderWidth: 0.2575, paper: .init(densityRange: 2.024, shape: 0.72, isoRange: isoRange))
    }

    static func stock(isoRange: Double = 90) throws -> FilmStock {
        var stock = try FilmStock.bundledDefault()
        stock.monochrome = film(isoRange: isoRange)
        stock.colorBalanceKelvin = 5500
        return stock
    }

    static func model(isoRange: Double = 90) throws -> FilmModel { try FilmModel(stock: stock(isoRange: isoRange)) }
}
