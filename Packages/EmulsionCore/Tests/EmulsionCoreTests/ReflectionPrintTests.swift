import CoreImage
import EmulsionFixtures
import Foundation
import Testing
import simd

@testable import EmulsionCore

/// Printing on photo paper (`FilmStock.Reflection`, MOV-213). The paper here is synthetic: round numbers, no product.
/// Not checked against real prints.
struct ReflectionPrintTests {
    // MARK: Optics

    /// Expected values recomputed independently in SciPy (MOV-213), at ρ = 0.90 without surface light.
    @Test(arguments: [(0.5, 1.07929), (0.1, 2.58642)])
    func densityMatchesTheReflectionEquation(_ transmittance: Double, _ expected: Double) {
        let reflectance = PaperOptics.reflectance(
            singlePassDensity: -log10(transmittance), baseReflectance: 0.9, surfaceReflectance: 0)
        #expect(abs(-log10(reflectance) - expected) < 0.0002)
    }

    /// Fujifilm's printer targets: matte 0.05 D under glossy at 2.00 and 0.10 D at 2.35 (docs/FILM-THEORY.md §4.3).
    @Test(arguments: [(2.0, 0.05), (2.35, 0.10)])
    func raisingTheSurfaceReflectanceGivesTheMatteLoss(_ glossyDensity: Double, _ loss: Double) {
        let matte = pow(10, -glossyDensity) + SyntheticPaper.matteSurface - SyntheticPaper.glossySurface
        #expect(abs(glossyDensity + log10(matte) - loss) < 0.01)
    }

    // MARK: Film model

    @Test(arguments: SyntheticPaper.surfaces)
    func printerLightsTimeMidGray(_ surface: Double) throws {
        let model = try SyntheticPaper.model(surface: surface)
        let midGray = model.render(SIMD3(repeating: 0.18))
        for c in 0..<3 { #expect(abs(midGray[c] - model.middleGrayOut) <= 1e-6) }
    }

    @Test(arguments: SyntheticPaper.surfaces)
    func neutralsRiseFromTheSurfaceLightToPaperWhite(_ surface: Double) throws {
        let model = try SyntheticPaper.model(surface: surface)
        let paper = try #require(model.paper)
        let grays = stride(from: -12.0, through: 10, by: 0.25).map { model.render(SIMD3(repeating: 0.18 * pow(2, $0))) }
        for (darker, lighter) in zip(grays, grays.dropFirst()) {
            for c in 0..<3 { #expect(lighter[c] >= darker[c]) }
        }
        for c in 0..<3 {
            #expect(grays[0][c] > surface / paper.white[c])
            #expect(paper.printed(logExposure: SIMD3(repeating: -20))[c] == 1)
        }
    }

    /// A photo's shadows must stay in order even where the paper's black is above the film's toe knee.
    @Test(arguments: SyntheticPaper.surfaces + [0.004, 0.01, 0.03])
    func displayValuesMapInOrderOntoThePaper(_ surface: Double) throws {
        let ends = try SyntheticPaper.model(surface: surface).softEnds
        let values = stride(from: 0.0, through: 1, by: 0.0005).map { $0 }
        let mapped = values.map(ends.compress)
        #expect(mapped[0] > 0)
        #expect(zip(mapped, mapped.dropFirst()).allSatisfy { $0 < $1 })
        #expect(zip(values, mapped).allSatisfy { abs(ends.expand($1) - $0) < 1e-9 })
    }

    @Test func aPaperTooFlatForPhotosIsRejected() throws {
        var stock = try SyntheticPaper.stock(surface: SyntheticPaper.glossySurface)
        stock.print.reflection?.gamma = SIMD3(repeating: 0.2)
        FilmStockTests.expectRejection(of: stock, mentioning: "too flat")
    }

    @Test func aMattePaperPrintsWeakerBlacks() throws {
        let black = SIMD3(repeating: 0.18 * pow(2, -10.0))
        let glossy = try SyntheticPaper.model(surface: SyntheticPaper.glossySurface).render(black)
        let matte = try SyntheticPaper.model(surface: SyntheticPaper.matteSurface).render(black)
        #expect(all(matte .> glossy))
    }

    // MARK: Kernels

    private let kernels = EmulsionTestCase.kernels

    /// Display-linear P3, over the prints the kernels' gamut fit leaves alone.
    @Test(arguments: SyntheticPaper.surfaces)
    func gpuMatchesSwift(_ surface: Double) throws {
        let model = try SyntheticPaper.model(surface: surface)
        let scenes = stride(from: -12.0, through: 10, by: 0.25).flatMap { stops in
            SyntheticPaper.tints.map { $0 * Float(0.18 * pow(2, stops)) }
        }
        let printed = try SyntheticPaper.linearP3(scenes) { image in
            try kernels.run(kernels.printing(on: model).filmSystemPlain, image.extent, [image] + model.kernelArguments())
        }
        var worst = 0.0
        var compared = 0
        for (scene, gpu) in zip(scenes, printed) {
            let swift = model.render(SIMD3<Double>(scene))
            guard simd_abs(ReferenceFit.fit(swift) - swift).max() < 1e-6 else { continue }
            worst = max(worst, simd_abs(gpu - swift).max())
            compared += 1
        }
        #expect(compared > scenes.count * 3 / 4, "only \(compared) of \(scenes.count) compared")
        #expect(worst < 1e-5, "largest difference \(worst) over \(compared)")
    }

    /// Finding a photo's scene inverts the print, so the paper must be in that kernel too.
    @Test func displayInversionPrintsBackOnPaper() throws {
        let model = try SyntheticPaper.model(surface: SyntheticPaper.glossySurface)
        let display: [SIMD3<Float>] = [[0.18, 0.18, 0.18], [0.45, 0.3, 0.22], [0.15, 0.25, 0.4], [0.7, 0.7, 0.7]]
        let scenes = try SyntheticPaper.linearP3(display) { image in
            try kernels.run(kernels.printing(on: model).displayToScene, image.extent, [image] + model.displayToSceneArguments())
        }
        for (value, scene) in zip(display, scenes) {
            let expected = model.sceneEstimate(fromDisplay: SIMD3<Double>(value))
            for c in 0..<3 { #expect(abs(scene[c] / expected[c] - 1) < 1e-3, "\(value): \(scene) vs \(expected)") }
        }
    }

    // MARK: Stock files

    @Test(arguments: FilmStockChoice.allCases)
    func bundledStocksStayOnPrintFilm(_ choice: FilmStockChoice) {
        let model = choice.model
        #expect(model.paper == nil)
        // lights and d0..d2, where the paper kernels read the surface and base.
        #expect(model.kernelArguments()[15..<19].allSatisfy { $0.w == 0 })
    }

    @Test func aFilmStockFileHasNoReflectionKey() throws {
        let json = try #require(String(data: FilmStock.bundledDefault().encoded(), encoding: .utf8))
        #expect(!json.contains("reflection"))
    }

    @Test func paperRoundTripsThroughJSON() throws {
        let stock = try SyntheticPaper.stock(surface: SyntheticPaper.matteSurface)
        #expect(try FilmStock(data: stock.encoded()) == stock)
    }

    @Test(arguments: InvalidPaper.allCases)
    func invalidPaperIsRejected(_ invalid: InvalidPaper) throws {
        var stock = try SyntheticPaper.stock(surface: SyntheticPaper.glossySurface)
        var paper = try #require(stock.print.reflection)
        invalid.spoil(&paper)
        stock.print.reflection = paper
        FilmStockTests.expectRejection(of: stock, mentioning: invalid.rawValue)
    }
}

/// Raw values are words the rejection's reason must contain.
enum InvalidPaper: String, CaseIterable {
    case notFinite = "finite"
    case zeroGamma = "gamma"
    case zeroRange = "dye range"
    case zeroShape = "shape"
    case negativeDiagonal = "diagonal"
    case singularMatrix = "invertible"
    case baseAboveOne = "base reflectance"
    case surfaceBelowZero = "surface reflectance"

    func spoil(_ paper: inout FilmStock.Reflection) {
        switch self {
        case .notFinite: paper.baseReflectance.y = .nan
        case .zeroGamma: paper.gamma.x = 0
        case .zeroRange: paper.dyeRange.z = 0
        case .zeroShape: paper.shape.y = 0
        case .negativeDiagonal: paper.dyeDensity[1, 1] = -1
        case .singularMatrix: paper.dyeDensity = simd_double3x3(rows: Array(repeating: SIMD3(1, 1, 1), count: 3))
        case .baseAboveOne: paper.baseReflectance.x = 1.01
        case .surfaceBelowZero: paper.surfaceReflectance = -0.001
        }
    }
}

/// A made-up photo paper on the default negative.
enum SyntheticPaper {
    static let glossySurface = 0.001
    static let matteSurface = 0.0022
    static let surfaces = [glossySurface, matteSurface]
    static let tints: [SIMD3<Float>] = [[1, 1, 1], [1, 0.85, 0.75], [0.8, 1, 0.85], [0.8, 0.85, 1]]

    static func stock(surface: Double) throws -> FilmStock {
        var stock = try FilmStock.bundledDefault()
        stock.print.reflection = FilmStock.Reflection(
            gamma: SIMD3(2.2, 1.9, 2.0), dyeRange: SIMD3(1.3, 1.1, 1.0), shape: SIMD3(0.75, 0.65, 0.9),
            dyeDensity: simd_double3x3(rows: [SIMD3(0.9, 0.05, -0.01), SIMD3(0.06, 0.85, 0.08), SIMD3(0.02, 0.06, 0.95)]),
            baseReflectance: SIMD3(0.90, 0.91, 0.93), surfaceReflectance: surface)
        return stock
    }

    static func model(surface: Double) throws -> FilmModel { try FilmModel(stock: stock(surface: surface)) }

    /// `colors` (linear P3) through `kernel`, back in linear P3.
    static func linearP3(_ colors: [SIMD3<Float>], through kernel: (CIImage) throws -> CIImage) throws -> [SIMD3<Double>] {
        Fixtures.encodedFloats(try kernel(Fixtures.row(colors, space: SceneFixtures.linearP3)), space: SceneFixtures.linearP3)
    }
}
