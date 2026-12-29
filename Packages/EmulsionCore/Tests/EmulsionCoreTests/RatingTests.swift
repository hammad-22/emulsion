import CoreImage
import EmulsionFixtures
import Testing
import simd

@testable import EmulsionCore

/// Rating a stock faster than box speed (MOV-148): the negative gets less light and the printer lights make up the
/// density mid-gray lost, so mid-gray prints the same and the shadows fall into the toe: there the negative's slope is
/// lower, so they lose less density than mid-gray did, and printed with the lower lights they come out lighter and
/// flatter (the grey, lifted blacks of an underexposed negative printed to a normal mid-gray).
struct RatingTests {
    static let ratings = [-2.0 / 3.0, -2, 1]

    /// The Swift mirror: mid-gray at 2^rating with `ratingPrinterLights` prints what mid-gray prints at box speed.
    @Test(arguments: FilmStockChoice.allCases, ratings)
    func midGrayPrintsTheSame(_ stock: FilmStockChoice, _ rating: Double) {
        let model = stock.model
        let rated = model.render(
            SIMD3(repeating: 0.18 * pow(2, rating)), glow: .zero, layerReturn: .zero, rating: model.ratingPrinterLights(stops: rating))
        let boxSpeed = model.render(SIMD3(repeating: 0.18))
        #expect(simd_reduce_max(simd_abs(rated - boxSpeed)) < 1e-9, "\(rated) vs \(boxSpeed)")
    }

    /// A thinner negative is printed with less light: rating faster lowers every printer light.
    @Test func ratingFasterLowersThePrinterLights() {
        let lights = FilmLook.tungstenStock.ratingPrinterLights(stops: -2.0 / 3.0)
        #expect(lights.max() < 0)
        #expect(FilmLook.tungstenStock.ratingPrinterLights(stops: 0) == .zero)
    }

    /// The rating's own printer lights are not Warmth or Tint: retention prints a rated stock's bright light on a gray target
    /// until the user times the print. The limit is under the 0.4 codes that taking them for timing would move.
    @Test(arguments: FilmStockChoice.allCases, [0.0, 1.0])
    func ratedHighlightsFollowTheMirror(_ stock: FilmStockChoice, _ warmth: Double) throws {
        let adjustments = RegressionCase.adjust { ($0.stock, $0.warmth, $0.ratingStops) = (stock, warmth, -2.0 / 3.0) }
        let tints: [SIMD3<Double>] = [SIMD3(1, 1, 1), SIMD3(1, 0.85, 0.7), SIMD3(0.75, 0.85, 1)]
        var colors: [SIMD3<Double>] = []
        for stops in stride(from: 0.0, through: 9, by: 0.25) {
            let gray: Double = 0.18 * pow(2, stops)
            for tint in tints { colors.append(tint * gray) }
        }
        let model = adjustments.model
        let rating = model.ratingPrinterLights(stops: adjustments.ratingStops)
        let printed = try ColorVolumeTests.printed([colors], adjustments)[0]
        for (light, gpu) in zip(colors, printed) {
            let mirror = model.render(
                light * pow(2, adjustments.ratingStops), lights: adjustments.printerLights, saturation: adjustments.printSaturation,
                glow: .zero, layerReturn: .zero, rating: rating)
            let codes = simd_abs(gpu - ColorVolumeTests.encoded(mirror)).max() * 255
            #expect(codes < 0.15, "\(codes) codes at \(light)")
        }
    }

    /// Rendered: mid-gray (a chromatic tint too, within a code) is unchanged by the rating, and a deep shadow four stops
    /// under prints lighter. Measured: 13.0 → 14.9 codes (luminance, ×255 encoded).
    @Test func renderKeepsMidGrayAndLiftsShadows() throws {
        let colors: [SIMD3<Float>] = [SIMD3(repeating: 0.18), SIMD3(0.2, 0.17, 0.15), SIMD3(repeating: 0.18 / 16)]
        let scene = Fixtures.row(colors, space: SceneFixtures.linearP3)
        var boxSpeed = Adjustments.neutral
        boxSpeed.stock = .tungsten
        var rated = boxSpeed
        rated.ratingStops = -2.0 / 3.0
        let before = EmulsionTestCase.codes(try EmulsionTestCase.render(scene, boxSpeed))
        let after = EmulsionTestCase.codes(try EmulsionTestCase.render(scene, rated))
        #expect(simd_reduce_max(simd_abs(after[0] - before[0])) < 0.05, "\(before[0]) → \(after[0])")
        #expect(simd_reduce_max(simd_abs(after[1] - before[1])) < 1, "\(before[1]) → \(after[1])")
        #expect(EmulsionTestCase.luma(after[2]) > EmulsionTestCase.luma(before[2]) + 0.5, "\(before[2]) → \(after[2])")
    }
}
