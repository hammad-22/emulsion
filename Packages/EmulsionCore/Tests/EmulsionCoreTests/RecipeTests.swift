import Foundation
import Testing

@testable import EmulsionCore

struct RecipeTests {
    @Test func roundTripExcludesPhotoSeed() throws {
        var settings = Adjustments()
        settings.warmth = 0.4
        settings.tint = -0.2
        settings.exposure = 1.2
        settings.seed = 999
        let recipe = try Recipe(name: "Evening", adjustments: settings)
        let data = try recipe.encoded()
        #expect(try Recipe.decode(data) == recipe)
        #expect(!String(decoding: data, as: UTF8.self).contains("seed"))
        #expect(recipe.applying(to: settings) == settings)
        settings.seed = 123
        #expect(recipe.applying(to: settings).seed == 123)
    }

    /// White balance describes the light one photo was shot under, so a recipe neither stores it
    /// nor changes it.
    @Test func photoKeepsItsWhiteBalance() throws {
        var settings = Adjustments()
        settings.warmth = 0.3
        settings.whiteBalance = CameraWhiteBalance(temperature: 3200, tint: 5)
        let recipe = try Recipe(name: "Tungsten", adjustments: settings)
        #expect(recipe.adjustments.whiteBalance == nil)
        #expect(try Recipe.decode(recipe.encoded()) == recipe)
        var photo = Adjustments()
        photo.whiteBalance = CameraWhiteBalance(temperature: 5600, tint: -4)
        let applied = recipe.applying(to: photo)
        #expect(applied.whiteBalance == photo.whiteBalance)
        #expect(applied.warmth == 0.3)
        #expect(recipe.matches(applied))
    }

    @Test(arguments: [Double.nan, .infinity, -.infinity, 3.01, -3.01])
    func rejectsInvalidExposure(_ value: Double) {
        var settings = Adjustments()
        settings.exposure = value
        #expect(throws: EmulsionError.invalidRecipe) { try Recipe(name: "Invalid", adjustments: settings) }
    }

    @Test func rejectsInvalidNamesAndEveryAdjustmentRange() throws {
        #expect(throws: EmulsionError.invalidRecipe) { try Recipe(name: "  ", adjustments: Adjustments()) }
        #expect(throws: EmulsionError.invalidRecipe) { try Recipe(name: "Bad\nName", adjustments: Adjustments()) }
        #expect(throws: EmulsionError.invalidRecipe) { try Recipe(name: String(repeating: "a", count: 81), adjustments: Adjustments()) }
        let paths: [WritableKeyPath<Adjustments, Double>] = [\.warmth, \.tint, \.color, \.highlights, \.shadows, \.halation]
        for path in paths {
            for value in [Double.nan, .infinity, -.infinity, -1.01, 1.01] {
                var settings = Adjustments()
                settings[keyPath: path] = value
                #expect(throws: EmulsionError.invalidRecipe) { try Recipe(name: "Bad", adjustments: settings) }
            }
        }
        for path in [\Adjustments.grain, \.halation] {
            var settings = Adjustments()
            settings[keyPath: path] = -0.01
            #expect(throws: EmulsionError.invalidRecipe) { try Recipe(name: "Bad", adjustments: settings) }
        }
        let outOfRange: [(WritableKeyPath<Adjustments, Double>, RenderProcess, Double)] = [
            (\.grain, .film, 1.01), (\.grain, .digicam, 1.01),
        ]
        for (path, process, value) in outOfRange {
            var settings = Adjustments()
            (settings.process, settings[keyPath: path]) = (process, value)
            #expect(throws: EmulsionError.invalidRecipe, "\(path) \(value)") { try Recipe(name: "Bad", adjustments: settings) }
        }
    }

    @Test func savedMetadataAlwaysFitsTheShareableFormat() {
        let oversizedGrapheme = "a" + String(repeating: "\u{0301}", count: Recipe.maximumFileSize)
        #expect(oversizedGrapheme.count == 1)
        #expect(throws: EmulsionError.invalidRecipe) { try Recipe(name: oversizedGrapheme, adjustments: Adjustments()) }
        #expect(throws: EmulsionError.invalidRecipe) { try Recipe(name: "Test", summary: oversizedGrapheme, adjustments: Adjustments()) }
    }

    @Test func curatedLooksAreValidDistinctAndSeedIndependent() throws {
        #expect(CuratedLooks.recipes.count == 6)
        #expect(Set(CuratedLooks.recipes.map(\.id)).count == 6)
        for recipe in CuratedLooks.recipes {
            #expect(try Recipe.decode(recipe.encoded()) == recipe)
            var settings = Adjustments()
            settings.seed = 817
            #expect(recipe.applying(to: settings).seed == 817)
        }
    }

    /// Format 2 and later store the backing beside the numeric adjustments, in one `adjustments` object, and
    /// require it; an unknown backing is rejected.
    @Test func backingIsRequired() throws {
        var unbacked = Adjustments()
        unbacked.backing = .unbacked
        let data = try Recipe(name: "Glow", adjustments: unbacked).encoded()
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["formatVersion"] as? Int == Recipe.formatVersion)
        let settings = try #require(object["adjustments"] as? [String: Any])
        #expect(settings.count == 16 && settings["backing"] as? String == "none")
        #expect(try Recipe.decode(data).adjustments.backing == .unbacked)
        let json = String(decoding: data, as: UTF8.self)
        let withoutBacking = json.replacingOccurrences(of: "\"backing\" : \"none\",", with: "")
        #expect(withoutBacking != json)
        #expect(throws: EmulsionError.invalidRecipe) { try Recipe.decode(Data(withoutBacking.utf8)) }
        let unknown = json.replacingOccurrences(of: "\"backing\" : \"none\"", with: "\"backing\" : \"felt\"")
        #expect(throws: EmulsionError.invalidRecipe) { try Recipe.decode(Data(unknown.utf8)) }
    }

    /// Format 4 (MOV-148, MOV-150) writes and requires the stock, the rating, the clipped-highlight estimate, scan
    /// toning and the light leak; an unknown stock is rejected.
    @Test func formatFourRequiresTheNightSettingsAndTheLeak() throws {
        let data = try Recipe(name: "Night", adjustments: Self.night).encoded()
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["formatVersion"] as? Int == Recipe.formatVersion)
        let settings = try #require(object["adjustments"] as? [String: Any])
        #expect(settings.count == 16 && settings["stock"] as? String == "tungsten")
        #expect(settings["lightLeak"] as? Double == 0.6 && settings["lightLeakVariation"] as? Int == 4_242)
        #expect(try Recipe.decode(data).adjustments == Self.night)
        let json = String(decoding: data, as: UTF8.self)
        for key in ["stock", "ratingStops", "highlightEnergyStops", "scanToning", "lightLeak", "lightLeakVariation"] {
            var trimmed = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            var adjustments = try #require(trimmed["adjustments"] as? [String: Any])
            adjustments[key] = nil
            trimmed["adjustments"] = adjustments
            #expect(throws: EmulsionError.invalidRecipe, "\(key)") {
                try Recipe.decode(JSONSerialization.data(withJSONObject: trimmed))
            }
        }
        let unknown = json.replacingOccurrences(of: "\"stock\" : \"tungsten\"", with: "\"stock\" : \"infrared\"")
        #expect(unknown != json)
        #expect(throws: EmulsionError.invalidRecipe) { try Recipe.decode(Data(unknown.utf8)) }
    }

    /// A format-2 recipe reads as exactly these settings and re-encodes to format 4 without loss.
    @Test func formatTwoReadsExactlyAndRewritesLosslessly() throws {
        let saved = """
            {
              "adjustments" : {
                "backing" : "undercoat",
                "color" : 0.2,
                "exposure" : -0.5,
                "grain" : 0.4,
                "halation" : 0.6,
                "highlights" : 0.1,
                "shadows" : -0.3,
                "tint" : 0.05,
                "warmth" : -0.25
              },
              "engineModel" : "emulsion-default-v1",
              "formatVersion" : 2,
              "id" : "3F2504E0-4F89-11D3-9A0C-0305E82C3301",
              "name" : "Dusk",
              "summary" : "Cool and soft."
            }
            """
        let recipe = try Recipe.decode(Data(saved.utf8))
        var expected = Adjustments()
        (expected.exposure, expected.warmth, expected.tint, expected.color) = (-0.5, -0.25, 0.05, 0.2)
        (expected.highlights, expected.shadows, expected.grain, expected.halation) = (0.1, -0.3, 0.4, 0.6)
        (expected.backing, expected.process, expected.stock) = (.undercoat, .film, .standard)
        (expected.ratingStops, expected.highlightEnergyStops, expected.scanToning) = (0, 0, 0)
        (expected.lightLeak, expected.lightLeakVariation) = (0, 0)
        #expect(recipe.adjustments == expected)
        #expect(recipe.name == "Dusk" && recipe.summary == "Cool and soft.")
        let rewritten = try recipe.encoded()
        let object = try #require(try JSONSerialization.jsonObject(with: rewritten) as? [String: Any])
        #expect(object["formatVersion"] as? Int == Recipe.formatVersion)
        let reread = try Recipe.decode(rewritten)
        #expect(reread == recipe && reread.adjustments == expected)
        #expect(try Recipe.decode(reread.encoded()) == reread)
    }

    /// Formats 1 and 2 have none of the format-3 settings; their keys there are unknown and ignored, so an older
    /// file prints as every older reader prints it.
    @Test func formatTwoIgnoresTheNightSettings() throws {
        let json = String(decoding: try Recipe(name: "Night", adjustments: Self.night).encoded(), as: UTF8.self)
        let formatTwo = json.replacingOccurrences(of: "\"formatVersion\" : \(Recipe.formatVersion)", with: "\"formatVersion\" : 2")
        #expect(formatTwo != json)
        let read = try Recipe.decode(Data(formatTwo.utf8)).adjustments
        #expect(read.stock == .standard && read.ratingStops == 0 && read.highlightEnergyStops == 0 && read.scanToning == 0)
        #expect(read.lightLeak == 0 && read.lightLeakVariation == 0)
        #expect(read.backing == .unbacked && read.halation == Self.night.halation)
    }

    /// A format-3 recipe as the film-stack release writes it, without the light leak, reads with no leak (B1).
    @Test func formatThreeWithoutTheLeakReadsWithNoLeak() throws {
        var object = try #require(
            try JSONSerialization.jsonObject(with: Recipe(name: "Night", adjustments: Self.night).encoded()) as? [String: Any])
        var settings = try #require(object["adjustments"] as? [String: Any])
        (settings["lightLeak"], settings["lightLeakVariation"]) = (nil, nil)
        (object["adjustments"], object["formatVersion"]) = (settings, 3)
        let read = try Recipe.decode(JSONSerialization.data(withJSONObject: object)).adjustments
        var expected = Self.night
        (expected.lightLeak, expected.lightLeakVariation) = (0, 0)
        #expect(read == expected)
    }

    /// Format 3 as this branch wrote it before format 4 (unreleased) keeps its leak; a format-3 file with only one of
    /// the two leak keys is rejected, and so is a format-4 file without them (in the test above).
    @Test func formatThreeWithTheLeakKeepsIt() throws {
        var object = try #require(
            try JSONSerialization.jsonObject(with: Recipe(name: "Night", adjustments: Self.night).encoded()) as? [String: Any])
        object["formatVersion"] = 3
        #expect(try Recipe.decode(JSONSerialization.data(withJSONObject: object)).adjustments == Self.night)
        for key in ["lightLeak", "lightLeakVariation"] {
            var settings = try #require(object["adjustments"] as? [String: Any])
            settings[key] = nil
            var trimmed = object
            trimmed["adjustments"] = settings
            #expect(throws: EmulsionError.invalidRecipe, "\(key)") { try Recipe.decode(JSONSerialization.data(withJSONObject: trimmed)) }
        }
    }

    /// The process changes only by applying a look, which replaces the leak with the look's own, so a film edit's leak
    /// is never left stored and unrendered under the digicam process (B3; docs/ENGINE.md, "Light leak").
    @Test func applyingADigicamLookClearsAFilmLeak() throws {
        let digicam = try #require(CuratedLooks.recipes.first { $0.adjustments.process == .digicam })
        var edit = Self.night
        edit.seed = 9
        let applied = digicam.applying(to: edit)
        #expect(applied.process == .digicam && applied.lightLeak == 0 && applied.lightLeakVariation == 0)
    }

    /// Format 5 (MOV-67) requires the color mixer; a format-4 file has none, and its key there is unknown and ignored.
    @Test func formatFiveCarriesTheColorMixer() throws {
        var edit = Adjustments()
        edit.colorMixer[.blue] = .init(hue: -0.25, saturation: 0.5, luminance: -0.75)
        let data = try Recipe(name: "Deep Sky", adjustments: edit).encoded()
        #expect(try Recipe.decode(data).adjustments == edit)
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["formatVersion"] = 4
        #expect(try Recipe.decode(JSONSerialization.data(withJSONObject: object)).adjustments.colorMixer.isNeutral)
        object["formatVersion"] = 5
        var settings = try #require(object["adjustments"] as? [String: Any])
        for invalid: Any? in [nil, ["blue": ["hue": 2, "saturation": 0, "luminance": 0]], ["blue": ["hue": 0]], "blue"] {
            settings["colorMixer"] = invalid
            object["adjustments"] = settings
            #expect(throws: EmulsionError.invalidRecipe) { try Recipe.decode(JSONSerialization.data(withJSONObject: object)) }
        }
    }

    private static var night: Adjustments {
        var a = Adjustments()
        a.stock = .tungsten
        a.ratingStops = -2.0 / 3.0
        a.backing = .unbacked
        a.halation = 1
        a.highlightEnergyStops = 6
        a.scanToning = 0.5
        a.lightLeak = 0.6
        a.lightLeakVariation = 4_242
        return a
    }

    /// The light leak's variation is a whole number in its range; anything else is rejected, not rounded or clamped.
    @Test func rejectsALightLeakVariationThatIsNotAWholeNumberInRange() throws {
        let json = String(decoding: try Recipe(name: "Night", adjustments: Self.night).encoded(), as: UTF8.self)
        for invalid in ["4242.5", "-1", "16777216", "\"4242\""] {
            let changed = json.replacingOccurrences(of: "\"lightLeakVariation\" : 4242", with: "\"lightLeakVariation\" : \(invalid)")
            #expect(changed != json)
            #expect(throws: EmulsionError.invalidRecipe, "\(invalid)") { try Recipe.decode(Data(changed.utf8)) }
        }
    }

    @Test func rejectsNightSettingsOutsideTheirRanges() {
        let invalid: [(WritableKeyPath<Adjustments, Double>, [Double])] = [
            (\.ratingStops, [-2.01, 2.01, .nan]), (\.highlightEnergyStops, [-0.01, 10.01, .infinity]), (\.scanToning, [-0.01, 1.01]),
            (\.lightLeak, [-0.01, 1.01, .nan]),
        ]
        for (path, values) in invalid {
            for value in values {
                var settings = Adjustments()
                settings[keyPath: path] = value
                #expect(throws: EmulsionError.invalidRecipe) { try Recipe(name: "Bad", adjustments: settings) }
            }
        }
    }

    /// Format 1 has no backing and prints with rem-jet. A `backing` key in a format-1 file is an
    /// unknown key: ignored, as every format-1 reader ignores it, so it cannot change rendering
    /// without a version change (docs/RECIPES.md).
    @Test func formatOneReadsAsRemJetAndIgnoresABacking() throws {
        var unbacked = Adjustments()
        unbacked.backing = .unbacked
        let json = String(decoding: try Recipe(name: "Glow", adjustments: unbacked).encoded(), as: UTF8.self)
        let formatOne = json.replacingOccurrences(of: "\"formatVersion\" : \(Recipe.formatVersion)", with: "\"formatVersion\" : 1")
        #expect(formatOne != json)
        #expect(try Recipe.decode(Data(formatOne.utf8)).adjustments.backing == .remJet)
        let withoutBacking = formatOne.replacingOccurrences(of: "\"backing\" : \"none\",", with: "")
        #expect(withoutBacking != formatOne)
        #expect(try Recipe.decode(Data(withoutBacking.utf8)).adjustments.backing == .remJet)
    }

    /// MOV-92: no film brand or stock names in the product.
    @Test func curatedLooksNameNoFilmBrandOrStock() {
        let banned = [
            "kodak", "fuji", "portra", "ektar", "velvia", "provia", "cinestill", "ilford", "agfa", "tri-x", "gold", "superia",
            "vision3",
        ]
        for recipe in CuratedLooks.recipes {
            let text = (recipe.name + " " + recipe.summary).lowercased()
            #expect(!banned.contains { text.contains($0) }, "\(recipe.name)")
        }
    }

    @Test func compatibilityAndCorruptionAreExplicit() throws {
        let data = try Recipe(name: "Test", adjustments: Adjustments()).encoded()
        let json = String(decoding: data, as: UTF8.self)
        for version in [0, Recipe.formatVersion + 1] {
            let changed = Data(
                json.replacingOccurrences(of: "\"formatVersion\" : \(Recipe.formatVersion)", with: "\"formatVersion\" : \(version)").utf8)
            #expect(throws: EmulsionError.recipeVersionUnsupported) { try Recipe.decode(changed) }
            #expect(throws: EmulsionError.recipeVersionUnsupported) { try JSONDecoder().decode(Recipe.self, from: changed) }
        }
        #expect(throws: EmulsionError.recipeModelUnsupported) {
            try Recipe.decode(Data(json.replacingOccurrences(of: RenderProcess.film.engineModel, with: "future-model").utf8))
        }
        for invalid in [
            "{}", "[]", "not json", json.replacingOccurrences(of: "\"halation\" : 0.35,", with: ""),
            json.replacingOccurrences(of: "\"halation\" : 0.35", with: "\"halation\" : -1"),
        ] {
            #expect(throws: EmulsionError.invalidRecipe) { try Recipe.decode(Data(invalid.utf8)) }
        }
        #expect(throws: EmulsionError.invalidRecipe) { try Recipe.decode(Data(repeating: 32, count: Recipe.maximumFileSize + 1)) }
    }
}
