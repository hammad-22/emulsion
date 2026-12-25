import Foundation
import Testing

@testable import EmulsionCore

/// Frozen recipe files, one per readable format, against literal values (docs/RECIPES.md, "When a version changes").
/// Every value is written out, so a changed default can't silently change what an old file reads as.
struct RecipeFormatFixtureTests {
    @Test(arguments: Recipe.readableFormatVersions)
    func everyReadableFormatReadsExactlyAndRewritesLosslessly(_ version: Int) throws {
        let saved = try Self.fixture("format-\(version)")
        #expect(try Self.object(saved)["formatVersion"] as? Int == version)
        let expected = try #require(Self.expected[version], "format \(version) needs a fixture and its expected values")
        let recipe = try Recipe.decode(saved)
        #expect(recipe.adjustments == expected)

        let rewritten = try recipe.encoded()
        #expect(try Self.object(rewritten)["formatVersion"] as? Int == Recipe.formatVersion)
        #expect(try Recipe.decode(rewritten) == recipe)
    }

    /// Any change to the keys or values written needs a new format, and so a new fixture.
    @Test(arguments: ["format-\(Recipe.formatVersion)", "format-\(Recipe.formatVersion)-digicam"])
    func theNewestFormatIsWrittenAsItsFixture(_ name: String) throws {
        let saved = try Self.fixture(name)
        let written = NSDictionary(dictionary: try Self.object(Recipe.decode(saved).encoded()))
        #expect(written == NSDictionary(dictionary: try Self.object(saved)))
    }

    @Test func aDigicamRecipeReadsExactly() throws {
        let recipe = try Recipe.decode(Self.fixture("format-4-digicam"))
        var expected = Self.adjustments(
            exposure: 0.5, warmth: 0.2, tint: 0, color: 0, highlights: 0, shadows: 0, grain: 0.75, halation: 0.4)
        expected.process = .digicam
        #expect(recipe.adjustments == expected)
    }

    /// Every identifier `main` has written; add to this list, never remove from it.
    @Test func everyEngineModelEverWrittenStaysReadable() {
        let written: [String: RenderProcess] = ["emulsion-default-v1": .film, "emulsion-digicam-v1": .digicam]
        for (engineModel, process) in written { #expect(RenderProcess(engineModel: engineModel) == process, "\(engineModel)") }
        for process in RenderProcess.allCases {
            #expect(written[process.engineModel] == process, "\(process.engineModel) is written but not listed here")
        }
    }

    /// A file from a later app, whatever it holds, asks for an update instead of being called damaged.
    @Test func aLaterFormatAsksForAnUpdate() throws {
        let later = #"{"formatVersion": \#(Recipe.formatVersion + 1), "engineModel": "emulsion-default-v9", "adjustments": []}"#
        #expect(throws: EmulsionError.recipeVersionUnsupported) { try Recipe.decode(Data(later.utf8)) }
        let messages = [EmulsionError.recipeVersionUnsupported, .recipeModelUnsupported, .invalidRecipe].map(\.localizedDescription)
        #expect(Set(messages).count == messages.count, "each refusal has its own message")
    }

    /// `adjustments` starts from `Adjustments()`, so a setting it doesn't list would take its new default unnoticed.
    @Test func everySettingHasAFrozenValue() {
        #expect(
            Mirror(reflecting: Adjustments()).children.count == 18,
            "a new setting needs a line in `adjustments`, at the value that prints as before it existed")
    }

    private static var expected: [Int: Adjustments] {
        let one = adjustments(exposure: 1.2, warmth: 0.4, tint: -0.2, color: 0, highlights: 0, shadows: 0, grain: 0.35, halation: 0.35)
        var two = adjustments(
            exposure: -0.5, warmth: -0.25, tint: 0.05, color: 0.2, highlights: 0.1, shadows: -0.3, grain: 0.4, halation: 0.6)
        two.backing = .undercoat
        var three = adjustments(
            exposure: 0.25, warmth: 0.1, tint: -0.05, color: -0.1, highlights: 0.3, shadows: 0.2, grain: 0.45, halation: 0.5)
        (three.backing, three.stock) = (.unbacked, .tungsten)
        (three.ratingStops, three.highlightEnergyStops, three.scanToning) = (-0.5, 6, 0.75)
        var four = adjustments(
            exposure: -0.25, warmth: -0.1, tint: 0.15, color: 0.05, highlights: -0.2, shadows: 0.35, grain: 0.3, halation: 0.65)
        (four.backing, four.stock) = (.unbacked, .tungsten)
        (four.ratingStops, four.highlightEnergyStops, four.scanToning) = (0.5, 8.5, 0.5)
        (four.lightLeak, four.lightLeakVariation) = (0.6, 4_242)
        return [1: one, 2: two, 3: three, 4: four]
    }

    /// A film edit with format 1's settings; every later setting is at the value that prints as format 1 did.
    private static func adjustments(
        exposure: Double, warmth: Double, tint: Double, color: Double, highlights: Double, shadows: Double, grain: Double,
        halation: Double
    ) -> Adjustments {
        var a = Adjustments()
        (a.exposure, a.warmth, a.tint, a.color) = (exposure, warmth, tint, color)
        (a.highlights, a.shadows, a.grain, a.halation) = (highlights, shadows, grain, halation)
        (a.process, a.backing, a.stock, a.seed, a.whiteBalance) = (.film, .remJet, .standard, 0, nil)
        (a.ratingStops, a.highlightEnergyStops, a.scanToning) = (0, 0, 0)
        (a.lightLeak, a.lightLeakVariation) = (0, 0)
        return a
    }

    private static func fixture(_ name: String) throws -> Data {
        try ColorReferences.reference(name, in: "References/Recipes")
    }

    private static func object(_ data: Data) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
