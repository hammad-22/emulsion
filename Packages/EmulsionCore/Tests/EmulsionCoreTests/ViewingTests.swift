import CoreImage
import EmulsionFixtures
import Foundation
import Testing
import simd

@testable import EmulsionCore

/// How the print is looked at (`FilmStock.Viewing`, MOV-214). The values here are only for testing: no stock sets any.
struct ViewingTests {
    private static let renderer = EmulsionTestCase.sharedRenderer
    static let cinema = FilmStock.Viewing(flareAmbient: 0.0016, surroundGamma: 0.8)
    static let scattering = FilmStock.Viewing(flareSceneMean: 0.02, surroundGamma: 0.9)

    private static func linearP3(_ image: CIImage) -> [SIMD3<Double>] {
        Fixtures.encodedFloats(image, space: SceneFixtures.linearP3)
    }
    private static func film(_ viewing: FilmStock.Viewing) -> FilmModel { FilmLook.stock.viewed(under: viewing) }

    // MARK: Values

    /// Expected values from MOV-214, computed from its equations.
    @Test(arguments: [
        (SIMD3(repeating: 0.0016), 1.0, SIMD3(repeating: 0.0031949)),
        (SIMD3(repeating: 0.1122), 0.8, SIMD3(repeating: 0.175098)),
        (SIMD3(0.30, 0.10, 0.05), 0.8, SIMD3(0.444260, 0.149152, 0.075375)),
        (SIMD3(0.02, 0.02, 0.80), 0.8, SIMD3(0.034539, 0.034539, 1.319243)),
    ])
    func matchesTheReferenceValues(_ light: SIMD3<Double>, _ gamma: Double, _ expected: SIMD3<Double>) {
        let model = Self.film(FilmStock.Viewing(flareAmbient: 0.0016, surroundGamma: gamma))
        #expect(simd_abs(model.viewed(light) - expected).max() < 1e-5)
    }

    @Test(arguments: [0, 0.0016, 0.01, 0.2], [0.5, 0.8, 1, 2])
    func whiteStaysWhite(_ flare: Double, _ gamma: Double) {
        let white = Self.film(FilmStock.Viewing(flareAmbient: flare, surroundGamma: gamma)).viewed(.one)
        #expect(simd_abs(white - 1).max() < 1e-12)
    }

    /// Flare equal to the light halves the contrast: the log-log slope there is L / (L + f).
    @Test func flareHalvesTheContrastWhereItEqualsTheLight() {
        let model = Self.film(FilmStock.Viewing(flareAmbient: 0.0016))
        let step = 1e-4
        let logs = [-step, step].map { log(model.viewed(SIMD3(repeating: 0.0016 * exp($0))).x) }
        #expect(abs((logs[1] - logs[0]) / (2 * step) - 0.5) < 1e-6)
    }

    @Test func theDefaultsAreTheIdentity() {
        let model = Self.film(FilmStock.Viewing())
        for light in [SIMD3<Double>.zero, SIMD3(0.3, 0.1, 0.05), .one] { #expect(model.viewed(light) == light) }
    }

    /// Brightening can carry a saturated blue out of P3; the gamut fit must bring it back, still blue.
    @Test func theGamutFitHoldsABrightenedBlue() {
        let viewed = Self.film(Self.cinema).viewed(SIMD3(0.02, 0.02, 0.8))
        #expect(viewed.z > 1)
        let fitted = ReferenceFit.fit(viewed)
        #expect(fitted.min() >= 0 && fitted.max() <= 1)
        #expect(fitted.z > 2 * max(fitted.x, fitted.y))
    }

    // MARK: Timing and photos

    @Test(arguments: ViewedMedium.allCases)
    func thePrintIsTimedBeforeItIsLookedAt(_ medium: ViewedMedium) throws {
        let plain = try medium.stock(viewing: nil)
        let viewed = try medium.stock(viewing: Self.cinema)
        let (a, b) = (try FilmModel(stock: plain), try FilmModel(stock: viewed))
        #expect(a.printerLights == b.printerLights)
        #expect(b.viewing == Self.cinema)
        let gray = b.render(SIMD3(repeating: 0.18))
        #expect(simd_abs(gray - b.viewed(SIMD3(repeating: b.middleGrayOut))).max() < 1e-5)
    }

    /// A photo's scene estimate is the default print's, which the default stock's own viewing must not change: a paper
    /// print or a viewfinder frame would undo a viewing they never add.
    @Test(arguments: [cinema, FilmStock.Viewing(flareAmbient: 0.01), FilmStock.Viewing(flareAmbient: 0.03, surroundGamma: 1.3)])
    func aPhotosSceneEstimateIgnoresTheViewing(_ viewing: FilmStock.Viewing) {
        for value in PrintStageChecks.display + [.zero, .one] {
            let display = SIMD3<Double>(value)
            #expect(Self.film(viewing).sceneEstimate(fromDisplay: display) == FilmLook.stock.sceneEstimate(fromDisplay: display))
        }
    }

    @Test(arguments: [cinema, scattering])
    func anUneditedPhotoComesBack(_ viewing: FilmStock.Viewing) throws {
        let photo = Fixtures.row(PrintStageChecks.display, space: SceneFixtures.linearP3)
        let negative = try Self.renderer.developer.sceneFromDisplay(photo)
        let shown = Self.linearP3(try Self.renderer.renderFilm(negative, .neutral, model: Self.film(viewing)))
        for (value, result) in zip(PrintStageChecks.display, shown) {
            #expect(simd_abs(result - SIMD3<Double>(value)).max() < 1e-3, "\(value): \(result)")
        }
    }

    /// Codes in order, and darker with less light, up to far more flare than any room has. Measured: a surround gamma of
    /// 0.8 turns codes 14 to 23 back by up to 3.6e-5 (0.12 codes) at −3 EV, which can't be seen.
    @Test(arguments: [cinema, FilmStock.Viewing(flareAmbient: 0.01), FilmStock.Viewing(flareAmbient: 0.03, surroundGamma: 1.3)])
    func editedPhotosKeepTheirTonesInOrder(_ viewing: FilmStock.Viewing) throws {
        let ramp = Fixtures.row(
            (0..<256).map { SIMD3(repeating: Float(InputColorSpace.displayP3.decode(signal: Double($0) / 255))) },
            space: SceneFixtures.linearP3)
        let negative = try Self.renderer.developer.sceneFromDisplay(ramp)
        var previous: [Double]?
        for stops in [2.0, 1, 0, -1, -2, -3] {
            let edit = RegressionCase.adjust { $0.exposure = stops }
            let shown = Self.linearP3(try Self.renderer.renderFilm(negative, edit, model: Self.film(viewing))).map(\.y)
            #expect(zip(shown, shown.dropFirst()).allSatisfy { $0 <= $1 + 5e-5 }, "\(stops) stops")
            if let previous { #expect(zip(shown, previous).allSatisfy { $0 <= $1 + 1e-6 }, "\(stops) stops") }
            previous = shown
        }
    }

    /// The viewfinder shows a gray as bright as the photo it previews.
    @Test func aViewfinderFrameGetsTheViewingOnce() throws {
        let model = Self.film(Self.cinema)
        let frame = Fixtures.row([SIMD3(repeating: Float(model.middleGrayOut))], space: SceneFixtures.linearP3)
        let shown = Self.linearP3(
            try Self.renderer.renderFilm(Self.renderer.developer.viewfinderNegative(from: frame), .neutral, model: model))[0]
        #expect(simd_abs(shown - model.render(SIMD3(repeating: 0.18))).max() < 2e-3)
    }

    @Test func displayInversionMatchesSwift() throws {
        try PrintStageChecks.expectDisplayInversionMatchesSwift(Self.film(Self.cinema))
        try PrintStageChecks.expectDisplayInversionMatchesSwift(FilmModel(stock: ViewedMedium.paper.stock(viewing: Self.cinema)))
    }

    // MARK: Kernels

    @Test(arguments: [ViewedMedium.film, .paper, .slide], [cinema, scattering])
    func gpuMatchesSwift(_ medium: ViewedMedium, _ viewing: FilmStock.Viewing) throws {
        let model = try FilmModel(stock: medium.stock(viewing: viewing))
        try PrintStageChecks.expectGPUMatchesSwift(model, minimumShare: 0.6)
        try PrintStageChecks.expectGPUMatchesSwift(
            model, lights: SIMD3(0.05, -0.03, 0.02), exposure: 0.5, saturation: 0.8, minimumShare: 0.6)
    }

    @Test func gpuMatchesSwiftInBlackAndWhite() throws {
        let model = try FilmModel(stock: ViewedMedium.blackAndWhite.stock(viewing: Self.cinema))
        let grays = stride(from: -12.0, through: 8, by: 0.25).map { SIMD3(repeating: Float(0.18 * exp2($0))) }
        let shown = Fixtures.linear(
            try Self.renderer.kernels.monochromePrint(Fixtures.row(grays, space: Fixtures.linearSRGB), on: model, .neutral))
        for (gray, gpu) in zip(grays, shown) {
            #expect(simd_abs(gpu - model.render(SIMD3<Double>(gray))).max() < 1e-5)
        }
    }

    /// Halation and light leaks have their own kernels, which must all show the same print under the viewing.
    @Test(arguments: ViewedMedium.allCases, [ViewedEdit.halation, .leak, .halationAndLeak])
    func everyKernelAddsTheSameViewing(_ medium: ViewedMedium, _ edit: ViewedEdit) throws {
        let model = try FilmModel(stock: medium.stock(viewing: Self.cinema))
        let plain = model.viewed(under: FilmStock.Viewing())
        let scene = Negative(image: Self.grayScene(width: 240), contract: .sceneReferred)
        let print = Self.linearP3(try Self.renderer.renderFilm(scene, edit.adjustments, model: plain))
        let viewed = Self.linearP3(try Self.renderer.renderFilm(scene, edit.adjustments, model: model))
        var compared = 0
        for (light, shown) in zip(print, viewed) {
            let expected = model.viewed(light)
            // Colors the gamut fit moves can't be viewed again from its output.
            guard [light, expected].allSatisfy({ simd_abs(ReferenceFit.fit($0) - $0).max() < 1e-5 }) else { continue }
            #expect(simd_abs(shown - expected).max() < 2e-4, "\(light): \(shown) vs \(expected)")
            compared += 1
        }
        #expect(compared > print.count / 2, "only \(compared) of \(print.count) compared")
    }

    /// A finished photo under edits has its own kernels: plain, with halation, and with a light leak.
    @Test(arguments: [ViewedMedium.film, .paper, .slide])
    func editedPhotosMatchSwift(_ medium: ViewedMedium) throws {
        let model = try FilmModel(stock: medium.stock(viewing: Self.cinema))
        let kernels = try EmulsionTestCase.kernels.printing(on: model)
        let photos = PrintStageChecks.display.map { model.sceneEstimate(fromDisplay: SIMD3<Double>($0)) }
        let (exposure, saturation, glow, returned) = (0.5, 0.8, SIMD3(0.3, 0.2, 0.1), SIMD3(0.05, 0.01, 0.0))
        let leak = SIMD3(0.02, 0.01, 0.005)
        func row(_ colors: [SIMD3<Double>]) -> CIImage {
            Fixtures.row(colors.map { SIMD3<Float>($0) }, space: SceneFixtures.linearP3)
        }
        let (scene, leaked) = (row(photos), row(photos.map { $0 + leak }))
        // The glow holds layer exposures, not a color, so it takes no conversion from P3.
        let glows = Fixtures.row(photos.map { _ in SIMD3<Float>(glow) }, space: Fixtures.linearSRGB)
        let ends = model.kernelArguments(exposure: exposure, saturation: saturation) + model.relativeArguments
        let halation = [CIVector(returned, w: 0)] + model.inverseSensitivityRows
        let plain = try EmulsionTestCase.kernels.run(kernels.filmSystemRelativePlain, scene.extent, [scene, scene] + ends)
        let halated = try EmulsionTestCase.kernels.run(
            kernels.filmSystemRelative, scene.extent, [scene, scene, glows] + ends + halation)
        let withLeak = try EmulsionTestCase.kernels.run(
            kernels.filmSystemRelativeLeaked, scene.extent, [leaked, scene, scene, glows] + ends + halation)
        let gain = pow(2, exposure)
        for (i, photo) in photos.enumerated() {
            let bare = model.renderRelative(estimate: photo, edited: photo * gain, lights: .zero, saturation: saturation)
            let glowing = model.renderRelative(
                estimate: photo, edited: photo * gain, lights: .zero, saturation: saturation, glow: glow * gain, layerReturn: returned)
            let leaking = model.renderRelative(
                estimate: photo, edited: (photo + leak) * gain, lights: .zero, saturation: saturation, glow: glow * gain,
                layerReturn: returned, unleaked: photo * gain)
            for (image, expected) in [(plain, bare), (halated, glowing), (withLeak, leaking)] {
                #expect(simd_abs(Self.linearP3(image)[i] - ReferenceFit.fit(expected)).max() < 1e-4, "\(medium) \(photo)")
            }
        }
    }

    /// The exported print LUT's kernel.
    @Test(arguments: [ViewedMedium.film, .paper])
    func printsFromTheNegativeMatchSwift(_ medium: ViewedMedium) throws {
        let model = try FilmModel(stock: medium.stock(viewing: Self.cinema))
        let kernel = try #require(try EmulsionTestCase.kernels.printing(on: model).cineonToPrint)
        let codes = stride(from: 0.15, through: 0.6, by: 0.05).map { SIMD3(repeating: $0) }
        let signals = Fixtures.row(codes.map { SIMD3<Float>($0) }, space: Fixtures.linearSRGB)
        let shown = Self.linearP3(
            try EmulsionTestCase.kernels.run(
                kernel, signals.extent, [signals] + model.kernelArguments() + model.cineonToPrintArguments))
        for (code, gpu) in zip(codes, shown) {
            let print = model.print(density: CineonLog.density(code: code * CineonLog.maximumCode))
            #expect(simd_abs(gpu - ReferenceFit.fit(print)).max() < 1e-4, "\(code): \(gpu) vs \(print)")
        }
    }

    @Test(arguments: FilmStockChoice.allCases)
    func bundledStocksHaveNoViewing(_ choice: FilmStockChoice) {
        #expect(choice.model.viewing.changesNothing)
    }

    // MARK: Frame mean

    /// A preview and its export must get the same flare.
    @Test func thePreviewAndTheExportMeasureTheSameFrame() throws {
        let model = Self.film(Self.scattering)
        let means = try [300, 1200, 4000].map {
            try Self.renderer.printedFrameMean(of: SceneFixtures.gradientScene(width: $0, height: $0 * 2 / 3), .neutral, on: model)
        }
        #expect(means[0] > 0.02 && means[0] < 0.9)
        for mean in means { #expect(abs(mean / means[0] - 1) < 0.01, "\(means)") }
    }

    /// Lamps far over white print as small white dots; averaged before the print, they would count as large ones.
    @Test func lampsCountAsThePrintShowsThem() throws {
        let scene = Fixtures.image(width: 1200, height: 900, space: Fixtures.linearSRGB) { x, y in
            SIMD3(repeating: x % 300 < 8 && y % 300 < 8 ? 60 : 0.02)
        }
        let model = Self.film(Self.scattering)
        let print = Self.linearP3(
            try Self.renderer.renderFilm(
                Negative(image: scene, contract: .sceneReferred), .neutral, model: model.viewed(under: FilmStock.Viewing())))
        let expected = EmulsionTestCase.mean(print.map(EmulsionTestCase.luma))
        let mean = try Self.renderer.printedFrameMean(of: scene, .neutral, on: model)
        #expect(abs(mean / expected - 1) < 0.01, "\(mean) against \(expected)")
    }

    @Test(arguments: ViewedMedium.allCases)
    func theFrameMeanIsThePrints(_ medium: ViewedMedium) throws {
        let model = try FilmModel(stock: medium.stock(viewing: Self.scattering))
        let mean = try Self.renderer.printedFrameMean(of: SceneFixtures.flat(0.18), .neutral, on: model)
        #expect(abs(mean - model.middleGrayOut) < 2e-4)
        let flat = Negative(image: SceneFixtures.flat(0.18), contract: .sceneReferred)
        let shown = Self.linearP3(try Self.renderer.renderFilm(flat, .neutral, model: model))[0]
        let expected = model.viewed(atFrameMean: model.middleGrayOut).viewed(SIMD3(repeating: model.middleGrayOut))
        #expect(simd_abs(shown - expected).max() < 1e-4)
    }

    /// Unedited photos come back, and a viewfinder doesn't pump: neither is measured.
    @Test(arguments: [InputContract.displayReferred, .previewEstimate, .sceneReferred, .nominalScene])
    func onlySceneLightIsMeasured(_ contract: InputContract) throws {
        let model = Self.film(Self.scattering)
        let set = try Self.renderer.settingFlare(of: model, for: SceneFixtures.flat(0.7), contract: contract, .neutral)
        let measured = contract == .sceneReferred || contract == .nominalScene
        #expect((set.viewing == model.viewing) == !measured)
        if !measured { #expect(set.viewing.flare() == 0.02 * FilmStock.Viewing.nominalFrameMean) }
    }

    @Test func constantFlareIsNotMeasured() throws {
        let model = Self.film(Self.cinema)
        let set = try Self.renderer.settingFlare(of: model, for: SceneFixtures.flat(0.7), contract: .sceneReferred, .neutral)
        #expect(set.viewing == Self.cinema)
    }

    // MARK: Stock files

    @Test func aStockFileWithoutViewingStaysWithoutIt() throws {
        let stock = try FilmStock.bundledDefault()
        #expect(stock.viewing == nil)
        let json = try #require(String(data: stock.encoded(), encoding: .utf8))
        #expect(!json.contains("viewing"))
    }

    @Test func missingFieldsAreTheDefaults() throws {
        let decoded = try JSONDecoder().decode(FilmStock.Viewing.self, from: Data(#"{"flareAmbient": 0.0016}"#.utf8))
        #expect(decoded == FilmStock.Viewing(flareAmbient: 0.0016))
        #expect(try JSONDecoder().decode(FilmStock.Viewing.self, from: Data("{}".utf8)).changesNothing)
    }

    @Test func viewingRoundTripsThroughJSON() throws {
        let stock = try ViewedMedium.film.stock(viewing: Self.cinema)
        #expect(try FilmStock(data: stock.encoded()) == stock)
    }

    @Test(arguments: [
        (FilmStock.Viewing(flareAmbient: -0.001), "ambient flare"), (FilmStock.Viewing(flareAmbient: 0.25), "ambient flare"),
        (FilmStock.Viewing(flareSceneMean: -0.1), "scene-mean flare"), (FilmStock.Viewing(flareSceneMean: .nan), "scene-mean flare"),
        (FilmStock.Viewing(surroundGamma: 0), "surround gamma"), (FilmStock.Viewing(surroundGamma: 2.1), "surround gamma"),
    ])
    func invalidViewingIsRejected(_ viewing: FilmStock.Viewing, _ reason: String) throws {
        FilmStockTests.expectRejection(of: try ViewedMedium.film.stock(viewing: viewing), mentioning: reason)
    }

    /// A projection's stray light isn't a paper print's.
    @Test func photoPaperDropsTheStocksViewing() throws {
        let stock = try ViewedMedium.film.stock(viewing: Self.cinema)
        #expect(try stock.printed(on: .bundled(named: "glossy-paper")).viewing == nil)
    }

    private static func grayScene(width: Int) -> CIImage {
        Fixtures.image(width: width, height: 40, space: Fixtures.linearSRGB) { x, _ in
            SIMD3(repeating: Float(0.18 * exp2(-9 + 13 * Double(x) / Double(width - 1))))
        }
    }
}

enum ViewedMedium: CaseIterable {
    case film, paper, slide, blackAndWhite

    func stock(viewing: FilmStock.Viewing?) throws -> FilmStock {
        var stock =
            switch self {
            case .film: try FilmStock.bundledDefault()
            case .paper: try SyntheticPaper.stock(surface: SyntheticPaper.glossySurface)
            case .slide: try SyntheticSlide.stock()
            case .blackAndWhite: try MonochromeFixture.stock()
            }
        stock.viewing = viewing
        return stock
    }
}

enum ViewedEdit {
    case halation, leak, halationAndLeak

    var adjustments: Adjustments {
        RegressionCase.adjust {
            if self != .leak { $0.halation = 1 }
            if self != .halation { $0.lightLeak = 0.5 }
        }
    }
}
