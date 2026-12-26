import EmulsionFixtures
import Foundation
import Testing
import simd

@testable import EmulsionCore

/// The paper print setting, `Adjustments.printMaterial` (MOV-213).
struct PaperPrintChoiceTests {
    private static func edit(_ change: (inout Adjustments) -> Void) -> Adjustments { RegressionCase.adjust(.neutral, change) }

    /// Every edit, look and default prints on film unless paper is chosen.
    @Test func paperIsOffUnlessChosen() {
        #expect(Adjustments().printMaterial == .film)
        #expect(Adjustments.defaults(for: .digicam).printMaterial == .film)
        #expect(CuratedLooks.recipes.allSatisfy { $0.adjustments.printMaterial == .film })
        #expect(Adjustments().model == FilmLook.stock)
    }

    /// Only the print changes: the negative, its light and the rendering choices stay the stock's.
    @Test(arguments: FilmStockChoice.allCases)
    func paperKeepsTheNegative(_ choice: FilmStockChoice) throws {
        let (film, paper) = (choice.model(on: .film), choice.model(on: .paper))
        #expect(film.paper == nil && paper.paper != nil)
        #expect(film.sensitivity == paper.sensitivity && film.colorBalanceKelvin == paper.colorBalanceKelvin)
        #expect(film.halationGreenShare == paper.halationGreenShare)
        for stops in [-6.0, -2, 0, 3] {
            let exposure = SIMD3(0, -0.2, -0.4) + stops * log10(2)
            #expect(film.negativeDyeAmount(exposure) == paper.negativeDyeAmount(exposure))
        }
    }

    /// Grays stay gray on both negatives: `PhotoPaper.layerContrast` matches the paper's layers to them. Without it red
    /// is up to 12% off green in the highlights. Below 2 stops under mid-gray the paper's own blacks differ by layer.
    @Test(arguments: FilmStockChoice.allCases)
    func graysPrintNeutral(_ choice: FilmStockChoice) {
        let model = choice.model(on: .paper)
        for stops in stride(from: -5.0, through: 5, by: 0.25) {
            let print = model.render(SIMD3(repeating: 0.18 * exp2(stops)))
            let encoded = SIMD3((0..<3).map { ColorMath.encodeSRGB(print[$0]) })
            #expect(encoded.max() - encoded.min() < 0.028, "\(stops) stops: \(encoded)")
        }
    }

    /// The whole render prints both negatives on the bundled paper as the Swift model does, for chromatic light.
    @Test(arguments: FilmStockChoice.allCases)
    func rendersMatchTheModel(_ choice: FilmStockChoice) throws {
        let light = [-3.0, -1, 0, 1].map { SIMD3(0.18, 0.15, 0.12) * exp2($0) }
        let edit = Self.edit { ($0.stock, $0.printMaterial) = (choice, .paper) }
        let prints = try SyntheticPaper.linearP3(light.map { SIMD3<Float>($0) }) { try EmulsionTestCase.render($0, edit) }
        for (light, print) in zip(light, prints) {
            let expected = choice.model(on: .paper).render(light)
            #expect(simd_length(print - expected) < 2e-3, "\(light): \(print) vs \(expected)")
        }
    }

    /// The switch changes a RAW photo and a finished one, and does nothing to the digicam process.
    @Test func paperChangesFilmPrintsOnly() throws {
        for contract in [InputContract.sceneReferred, .displayReferred] {
            func codes(_ a: Adjustments) throws -> [SIMD3<Double>] {
                EmulsionTestCase.codes(try EmulsionTestCase.render(SceneFixtures.chart24(), a, contract: contract))
            }
            let (film, paper) = (try codes(.neutral), try codes(Self.edit { $0.printMaterial = .paper }))
            #expect(zip(film, paper).contains { simd_length($0 - $1) > 10 }, "\(contract)")
        }
        let digicam = RegressionCase.digicamLook
        let onPaper = RegressionCase.adjust(digicam) { $0.printMaterial = .paper }
        let grid = RegressionCase.chart24Grid()
        let before = EmulsionTestCase.codes(try EmulsionTestCase.render(grid, digicam))
        #expect(EmulsionTestCase.codes(try EmulsionTestCase.render(grid, onPaper)) == before)
    }

    /// MOV-92: the shipped file names no maker or product, and says it isn't checked against real prints.
    @Test func thePaperFileIsBrandFreeAndSaysItIsUnchecked() throws {
        let text = String(decoding: try FilmStock.bundledFile(named: "glossy-paper"), as: UTF8.self)
        for word in ["kodak", "alaris", "endura", "fuji", "crystal archive", "e-4070", "vision3"] {
            #expect(!text.localizedCaseInsensitiveContains(word), "\(word)")
        }
        #expect(text.contains("Not checked against real prints"))
        #expect(try PhotoPaper.bundled(named: "glossy-paper").formatVersion == PhotoPaper.supportedFormatVersion)
        #expect(throws: EmulsionError.self) { try PhotoPaper.bundled(named: "emulsion-default") }
    }
}
