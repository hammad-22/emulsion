import CoreImage
import EmulsionFixtures
import Foundation
import Testing
import simd

@testable import EmulsionCore

/// Slide film (`FilmStock.Slide`, MOV-221). The slide here is synthetic: round numbers, no product. Not checked against
/// real slides.
struct SlideFilmStageTests {
    private let kernels = EmulsionTestCase.kernels

    // MARK: Film model

    /// Stops from mid-gray and dye amounts, from MOV-221; recomputed in NumPy.
    @Test(arguments: [
        (0.0, SIMD3(1.0948, 1.0957, 1.0989)), (2, SIMD3(0.3017, 0.2818, 0.2666)), (-4, SIMD3(2.8718, 3.0439, 3.1209)),
    ])
    func curveFallsWithExposure(_ stops: Double, _ expected: SIMD3<Double>) {
        let amount = FilmModel.Slide(SyntheticSlide.slide()).dyeAmount(SIMD3(repeating: stops * log10(2)))
        #expect(simd_abs(amount - expected).max() < 5e-5)
    }

    @Test(arguments: FilmStock.Slide.Light.allCases)
    func exposureTimesMidGray(_ light: FilmStock.Slide.Light) throws {
        let model = try SyntheticSlide.model(light: light)
        #expect(simd_abs(model.render(SIMD3(repeating: 0.18)) - model.middleGrayOut).max() <= 1e-6)
    }

    @Test(arguments: FilmStock.Slide.Light.allCases)
    func neutralsRiseToClearFilm(_ light: FilmStock.Slide.Light) throws {
        let model = try SyntheticSlide.model(light: light)
        let slide = try #require(model.slide)
        let grays = stride(from: -12.0, through: 12, by: 0.25).map { stops in
            slide.viewed(dyeAmount: slide.dyeAmount(SIMD3(repeating: stops * log10(2)) - model.printerLights))
        }
        // Below −9 stops red may fall by under 1e-7: clearing magenta adds green light, which P3 red counts against itself.
        for (darker, lighter) in zip(grays, grays.dropFirst()) { #expect((lighter - darker).min() > -1e-7) }
        #expect(grays[0].min() > 0)
        #expect(simd_abs(slide.viewed(dyeAmount: .zero) - 1).max() < 1e-12)
    }

    /// MOV-221's acceptance: within 0.25 Delta E76 of 10 nm sums over the same span, clear film white in both. It holds
    /// for these dyes, not for every set (docs/CONSTANTS.md, "SlideViewing").
    @Test(arguments: FilmStock.Slide.Light.allCases)
    func sixteenWavelengthsShowTheColorsOfTenNanometers(_ light: FilmStock.Slide.Light) {
        let grid = stride(from: 400.0, through: 700, by: 10).map { $0 }
        let bare = grid.map { nanometers in
            AnalyticObserver.xyz(nanometers: nanometers)
                * PlanckianIlluminant.relativePower(nanometers: nanometers, kelvin: light.kelvin)
        }
        let base = grid.map(SyntheticSlide.base)
        let dyes = grid.map { SyntheticSlide.dyes($0) }
        func seen(_ amount: SIMD3<Double>) -> SIMD3<Double> {
            grid.indices.reduce(.zero) { $0 + bare[$1] * pow(10, -(base[$1] + dot(dyes[$1], amount))) }
        }
        let toXYZ = ColorMath.xyzFromLinearP3
        let d65 = ColorMath.xyz(InputColorSpace.displayP3.primaries.white)
        let adapted = toXYZ.inverse * ColorMath.bradford(fromWhite: bare.reduce(.zero, +), toWhite: d65)
        let clear = adapted * seen(.zero)
        let slide = FilmModel.Slide(SyntheticSlide.slide(light: light))
        let steps = stride(from: 0.0, through: 3, by: 0.5)
        var worst = 0.0
        for cyan in steps {
            for magenta in steps {
                for yellow in steps {
                    let amount = SIMD3(cyan, magenta, yellow)
                    let expected = ColorMath.cieLab(fromXYZ: toXYZ * (adapted * seen(amount) / clear), white: d65)
                    let shown = ColorMath.cieLab(fromXYZ: toXYZ * slide.viewed(dyeAmount: amount), white: d65)
                    worst = max(worst, simd_length(shown - expected))
                }
            }
        }
        #expect(worst < 0.25, "largest Delta E76 \(worst)")
    }

    /// The bare light is white whatever its color: the eye adapts to it.
    @Test(arguments: FilmStock.Slide.Light.allCases)
    func bareLightIsDisplayWhite(_ light: FilmStock.Slide.Light) {
        let white = FilmModel.Slide.displayWeights(of: light).reduce(.zero, +)
        #expect(simd_abs(white - 1).max() < 1e-12)
    }

    /// More of a printer light darkens a print; the control must not reverse on a slide.
    @Test func printerLightsDarkenASlideAsTheyDoAPrint() throws {
        let gray = SIMD3(repeating: 0.18)
        for model in [FilmLook.stock, try SyntheticSlide.model()] {
            #expect(all(model.render(gray, lights: SIMD3(repeating: 0.1)) .< model.render(gray)))
        }
    }

    @Test func aRatingIsNotCorrectedInAPrint() throws {
        #expect(try SyntheticSlide.model().ratingPrinterLights(stops: 1) == .zero)
    }

    // MARK: Kernels

    @Test(arguments: FilmStock.Slide.Light.allCases)
    func gpuMatchesSwift(_ light: FilmStock.Slide.Light) throws {
        try PrintStageChecks.expectGPUMatchesSwift(SyntheticSlide.model(light: light), minimumShare: 0.5)
    }

    @Test func gpuMatchesSwiftUnderEdits() throws {
        try PrintStageChecks.expectGPUMatchesSwift(
            SyntheticSlide.model(), lights: SIMD3(0.05, -0.03, 0.02), exposure: 0.5, saturation: 0.8, minimumShare: 0.5)
    }

    @Test func displayInversionShowsThePhotoAgain() throws {
        let model = try SyntheticSlide.model()
        try PrintStageChecks.expectDisplayInversionMatchesSwift(model)
        let display = PrintStageChecks.display
        let shown = try SyntheticPaper.linearP3(display) { image in
            let scene = try kernels.run(
                kernels.printing(on: model).displayToScene, image.extent, [image] + model.displayToSceneArguments())
            return try kernels.run(
                kernels.printing(on: model).filmSystemRelativePlain, image.extent,
                [scene, scene] + model.kernelArguments() + model.relativeArguments)
        }
        for (value, photo) in zip(display, shown) { #expect(simd_abs(photo - SIMD3<Double>(value)).max() < 1e-3) }
    }

    /// A saturated photo color is outside P3 on the slide, one channel at or below 0. Edits scale the photo by the change
    /// in its slide, so that channel must not blow up.
    @Test func editsKeepSaturatedPhotosInRange() throws {
        let model = try SyntheticSlide.model()
        let levels: [Float] = [0.01, 0.1, 0.3, 0.6, 0.95]
        let display = levels.flatMap { r in levels.flatMap { g in levels.map { SIMD3(r, g, $0) } } }
        let photos = display.map { SIMD3<Double>($0) }
        let estimates = photos.map(model.sceneEstimate)
        #expect(estimates.contains { model.render($0).min() < 0 }, "no color tests the case")
        for (exposure, saturation) in [(0.0, 1.0), (0.5, 1), (-2, 1), (0, 0), (0, 1.5)] {
            let kernels = EmulsionTestCase.kernels
            let shown = try SyntheticPaper.linearP3(display) { image in
                let scene = try kernels.run(
                    kernels.printing(on: model).displayToScene, image.extent, [image] + model.displayToSceneArguments())
                return try kernels.run(
                    kernels.printing(on: model).filmSystemRelativePlain, image.extent,
                    [scene, scene] + model.kernelArguments(exposure: exposure, saturation: saturation) + model.relativeArguments)
            }
            var worst = 0.0
            for (i, photo) in photos.enumerated() {
                let swift = model.renderRelative(
                    estimate: estimates[i], edited: estimates[i] * pow(2, exposure), lights: .zero, saturation: saturation)
                #expect(swift.max() < 1.6 && swift.min() > 0, "\(photo) at \(exposure) EV, saturation \(saturation): \(swift)")
                if exposure == 0, saturation == 1 { #expect(simd_abs(swift - photo).max() < 1e-6) }
                worst = max(worst, simd_abs(shown[i] - ReferenceFit.fit(swift, photo: photo)).max())
            }
            #expect(worst < 2e-3, "GPU differs by \(worst) at \(exposure) EV, saturation \(saturation)")
        }
    }

    /// Broad dyes couple the channels, so timing takes more sweeps than a print needs.
    @Test func broadDyesAreTimed() throws {
        var stock = try SyntheticSlide.stock()
        stock.slide?.offset = SIMD3(repeating: -0.1)
        stock.slide?.dyeDensity = FilmStock.Slide.wavelengths.map { SyntheticSlide.dyes($0, widened: 1.6) }
        #expect(throws: Never.self) { try FilmModel(stock: stock) }
    }

    /// The kernels with halation and a light leak take the same wavelengths; at zero both are the plain slide.
    @Test func everyKernelVariantShowsTheSameSlide() throws {
        let model = try SyntheticSlide.model()
        let slide = try kernels.printing(on: model)
        let film = model.kernelArguments()
        let halation = Halation.kernelArguments(for: model, amount: 0, backing: .unbacked, maxReturn: Halation.maxReturn, tuning: .approved)
        let none = CIImage(color: .clear)
        let scenes = PrintStageChecks.scenes
        func shown(_ kernel: CIColorKernel, _ arguments: (CIImage) -> [Any]) throws -> [SIMD3<Double>] {
            try SyntheticPaper.linearP3(scenes) { try kernels.run(kernel, $0.extent, arguments($0)) }
        }
        let plain = try shown(slide.filmSystemPlain) { [$0] + film }
        let halated = try shown(slide.filmSystem) { [$0, none] + film + halation }
        let relativePlain = try shown(slide.filmSystemRelativePlain) { [$0, $0] + film + model.relativeArguments }
        let relative = try shown(slide.filmSystemRelative) { [$0, $0, none] + film + model.relativeArguments + halation }
        let leaked = try shown(slide.filmSystemRelativeLeaked) { [$0, $0, $0, none] + film + model.relativeArguments + halation }
        for i in scenes.indices {
            #expect(simd_abs(halated[i] - plain[i]).max() < 1e-5)
            #expect(simd_abs(relative[i] - relativePlain[i]).max() < 1e-5)
            #expect(simd_abs(leaked[i] - relativePlain[i]).max() < 1e-5)
        }
    }

    // MARK: Stock files

    @Test func aSlideOnPhotoPaperIsRejected() throws {
        var stock = try SyntheticPaper.stock(surface: SyntheticPaper.glossySurface)
        stock.slide = SyntheticSlide.slide()
        FilmStockTests.expectRejection(of: stock, mentioning: "photo paper")
    }

    @Test(arguments: FilmStockChoice.allCases)
    func bundledStocksAreNotSlides(_ choice: FilmStockChoice) {
        #expect(choice.model.slide == nil)
        #expect(choice.model.kernelArguments().count == 19)
    }

    @Test func aFilmStockFileHasNoSlideKey() throws {
        let json = try #require(String(data: FilmStock.bundledDefault().encoded(), encoding: .utf8))
        #expect(!json.contains("slide"))
    }

    @Test func slideRoundTripsThroughJSON() throws {
        let stock = try SyntheticSlide.stock(light: .xenonProjector)
        #expect(try FilmStock(data: stock.encoded()) == stock)
    }

    @Test(arguments: InvalidSlide.allCases)
    func invalidSlideIsRejected(_ invalid: InvalidSlide) throws {
        var stock = try SyntheticSlide.stock()
        var slide = try #require(stock.slide)
        invalid.spoil(&slide)
        stock.slide = slide
        FilmStockTests.expectRejection(of: stock, mentioning: invalid.rawValue)
    }

    /// Unequal bends turn back by up to 0.008 on a real sheet's fit; that much is accepted.
    @Test func slightlyUnequalBendsAreAccepted() throws {
        var stock = try SyntheticSlide.stock()
        stock.slide?.highlightWidth = SIMD3(repeating: 0.45)
        #expect(throws: Never.self) { try FilmModel(stock: stock) }
    }
}

/// Raw values are words the rejection's reason must contain.
enum InvalidSlide: String, CaseIterable {
    case missingWavelength = "wavelengths"
    case notFinite = "finite"
    case zeroGamma = "gamma"
    case zeroHighlightWidth = "highlight width"
    case zeroShadowWidth = "shadow width"
    case crossedBends = "above its shadow"
    case negativeDye = "dye density"
    case negativeBase = "base density"
    case turningBack = "must fall"
    case opaqueBase = "must pass"

    func spoil(_ slide: inout FilmStock.Slide) {
        switch self {
        case .missingWavelength: slide.baseDensity.removeLast()
        case .notFinite: slide.dyeDensity[3].y = .nan
        case .zeroGamma: slide.gamma.x = 0
        case .zeroHighlightWidth: slide.highlightWidth.z = 0
        case .zeroShadowWidth: slide.shadowWidth.y = 0
        case .crossedBends: slide.shadowExposure.x = slide.highlightExposure.x
        case .negativeDye: slide.dyeDensity[0].x = -0.01
        case .negativeBase: slide.baseDensity[0] = -0.01
        case .turningBack: slide.highlightWidth.y = 1.4
        case .opaqueBase: slide.baseDensity = slide.baseDensity.map { _ in 400 }
        }
    }
}

/// A made-up slide film: the test curves and Gaussian dyes of MOV-221's research note.
enum SyntheticSlide {
    /// Density of the base at one wavelength, nm.
    static func base(_ nanometers: Double) -> Double { 0.10 + 0.04 * exp(-(nanometers - 400) / 100) }

    /// Densities per unit of cyan, magenta and yellow dye; one unit of each is about a neutral 1.0 at 5000 K.
    static func dyes(_ nanometers: Double, widened: Double = 1) -> SIMD3<Double> {
        func band(_ peak: Double, _ width: Double) -> Double { exp(-0.5 * pow((nanometers - peak) / (width * widened), 2)) }
        let cyan = band(655, 52) + 0.14 * band(535, 48) + 0.11 * band(415, 38)
        let magenta = band(548, 38) + 0.18 * band(430, 36) + 0.03 * band(635, 35)
        let yellow = band(445, 36) + 0.05 * band(515, 28)
        return SIMD3(0.866651, 0.735879, 0.744684) * SIMD3(cyan, magenta, yellow)
    }

    static func slide(light: FilmStock.Slide.Light = .lightTable) -> FilmStock.Slide {
        let wavelengths = FilmStock.Slide.wavelengths
        return FilmStock.Slide(
            offset: .zero, gamma: SIMD3(1.72, 1.78, 1.82), highlightExposure: SIMD3(0.62, 0.60, 0.59),
            highlightWidth: SIMD3(0.24, 0.23, 0.22), shadowExposure: SIMD3(-1.20, -1.38, -1.45),
            shadowWidth: SIMD3(0.22, 0.24, 0.25), dyeDensity: wavelengths.map { dyes($0) }, baseDensity: wavelengths.map(base), light: light
        )
    }

    static func stock(light: FilmStock.Slide.Light = .lightTable) throws -> FilmStock {
        var stock = try FilmStock.bundledDefault()
        stock.slide = slide(light: light)
        return stock
    }

    static func model(light: FilmStock.Slide.Light = .lightTable) throws -> FilmModel { try FilmModel(stock: stock(light: light)) }
}
