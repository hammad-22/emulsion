import EmulsionCore
import Foundation
import Testing

@testable import EmulsionKit

/// Library indexes as earlier builds of `main` wrote them (docs/RECIPES.md, "When a version changes"). They stand for
/// files people have: add one when the saved edit gains a field, never edit one.
@MainActor
struct SavedLibraryTests {
    private static let id = "6B1F0C52-9D3E-4A77-8C21-5E0A4D7B9F10"

    /// 10 Nov 2026, before RAW white balance and render processes.
    private static let beforeProcesses = """
        [{"id": "\(id)", "created": 784000000, "fileName": "\(id).jpg", "isRAW": false,
          "adjustments": {"exposure": 0.5, "warmth": 0.2, "tint": -0.1, "color": 0.3, "highlights": 0.4, "shadows": -0.2,
                          "grain": 0.25, "halation": 0.6, "seed": 428}}]
        """

    /// 15 Nov 2026, before the film backing, the second stock and the night settings.
    private static let beforeStocks = """
        [{"id": "\(id)", "created": 784500000, "fileName": "\(id).jpg", "isRAW": false,
          "adjustments": {"exposure": 0.5, "warmth": 0.2, "tint": -0.1, "color": 0.3, "highlights": 0.4, "shadows": -0.2,
                          "grain": 0.25, "halation": 0.6, "process": "digicam", "seed": 428,
                          "whiteBalance": {"temperature": 3200, "tint": 5}}}]
        """

    /// 7 Dec 2026, with every setting of recipe format 4.
    private static let withLightLeak = """
        [{"id": "\(id)", "created": 786000000, "fileName": "\(id).jpg", "isRAW": false,
          "adjustments": {"exposure": 0.5, "warmth": 0.2, "tint": -0.1, "color": 0.3, "highlights": 0.4, "shadows": -0.2,
                          "grain": 0.25, "halation": 0.6, "backing": "none", "process": "film", "seed": 7012428,
                          "stock": "tungsten", "ratingStops": -0.5, "highlightEnergyStops": 8.5, "scanToning": 0.75,
                          "lightLeak": 0.6, "lightLeakVariation": 4242}}]
        """

    /// 25 Dec 2026, with every setting of recipe format 5.
    private static let withColorMixer = """
        [{"id": "\(id)", "created": 788000000, "fileName": "\(id).jpg", "isRAW": false,
          "adjustments": {"exposure": 0.5, "warmth": 0.2, "tint": -0.1, "color": 0.3, "highlights": 0.4, "shadows": -0.2,
                          "grain": 0.25, "halation": 0.6, "backing": "none", "process": "film", "seed": 7012428,
                          "stock": "tungsten", "ratingStops": -0.5, "highlightEnergyStops": 8.5, "scanToning": 0.75,
                          "lightLeak": 0.6, "lightLeakVariation": 4242,
                          "colorMixer": {"green": {"hue": -0.6, "saturation": -0.5, "luminance": 0.15},
                                         "blue": {"hue": 0.3, "saturation": 0.5, "luminance": -0.4}}}}]
        """

    /// 26 Dec 2026, with every setting of recipe format 6.
    private static let withPaperPrint = """
        [{"id": "\(id)", "created": 788100000, "fileName": "\(id).jpg", "isRAW": false,
          "adjustments": {"exposure": 0.5, "warmth": 0.2, "tint": -0.1, "color": 0.3, "highlights": 0.4, "shadows": -0.2,
                          "grain": 0.25, "halation": 0.6, "backing": "none", "process": "film", "seed": 7012428,
                          "stock": "tungsten", "ratingStops": -0.5, "highlightEnergyStops": 8.5, "scanToning": 0.75,
                          "lightLeak": 0.6, "lightLeakVariation": 4242, "colorMixer": {}, "printMaterial": "paper"}}]
        """

    /// 29 Dec 2026, with a photo's own crop, straighten, turn and flip (MOV-236).
    private static let withFraming = """
        [{"id": "\(id)", "created": 788400000, "fileName": "\(id).jpg", "isRAW": false,
          "adjustments": {"exposure": 0.5, "warmth": 0.2, "tint": -0.1, "color": 0.3, "highlights": 0.4, "shadows": -0.2,
                          "grain": 0.25, "halation": 0.6, "backing": "none", "process": "film", "seed": 7012428,
                          "stock": "tungsten", "ratingStops": -0.5, "highlightEnergyStops": 8.5, "scanToning": 0.75,
                          "lightLeak": 0.6, "lightLeakVariation": 4242, "colorMixer": {}, "printMaterial": "film",
                          "framing": {"isFlipped": true, "quarterTurns": 3, "straightenDegrees": -2.5,
                                      "crop": {"centerX": 0.4, "centerY": 0.6, "width": 0.5, "height": 0.25}}}}]
        """

    @Test func anIndexFromBeforeProcessesPrintsAsFilm() async throws {
        try await check(Self.beforeProcesses, opensAs: Self.sharedSettings)
    }

    @Test func anIndexFromBeforeStocksKeepsItsProcessAndWhiteBalance() async throws {
        var expected = Self.sharedSettings
        expected.process = .digicam
        expected.whiteBalance = CameraWhiteBalance(temperature: 3200, tint: 5)
        try await check(Self.beforeStocks, opensAs: expected)
    }

    @Test func anIndexWithTheLightLeakOpensUnchanged() async throws {
        try await check(Self.withLightLeak, opensAs: Self.lightLeakSettings)
    }

    @Test func anIndexWithTheColorMixerOpensUnchanged() async throws {
        var expected = Self.lightLeakSettings
        expected.colorMixer[.green] = .init(hue: -0.6, saturation: -0.5, luminance: 0.15)
        expected.colorMixer[.blue] = .init(hue: 0.3, saturation: 0.5, luminance: -0.4)
        try await check(Self.withColorMixer, opensAs: expected)
    }

    @Test func anIndexWithThePaperPrintOpensUnchanged() async throws {
        var expected = Self.lightLeakSettings
        expected.printMaterial = .paper
        try await check(Self.withPaperPrint, opensAs: expected)
    }

    @Test func anIndexWithAFramingOpensUnchanged() async throws {
        var expected = Self.lightLeakSettings
        (expected.framing.isFlipped, expected.framing.quarterTurns, expected.framing.straightenDegrees) = (true, 3, -2.5)
        expected.framing.crop = .init(centerX: 0.4, centerY: 0.6, width: 0.5, height: 0.25)
        try await check(Self.withFraming, opensAs: expected)
    }

    private static var lightLeakSettings: Adjustments {
        var expected = sharedSettings
        (expected.backing, expected.stock, expected.seed) = (.unbacked, .tungsten, 7_012_428)
        (expected.ratingStops, expected.highlightEnergyStops, expected.scanToning) = (-0.5, 8.5, 0.75)
        (expected.lightLeak, expected.lightLeakVariation) = (0.6, 4_242)
        return expected
    }

    /// `sharedSettings` starts from `Adjustments()`, so a setting it doesn't list would take its new default unnoticed.
    @Test func everySettingHasAFrozenValue() {
        #expect(
            Mirror(reflecting: Adjustments()).children.count == 21,
            "a new setting needs a line in `sharedSettings`, at the value that prints as before it existed")
    }

    /// The edit opens as `expected`, and still does after this version has saved the index for another photo.
    private func check(_ index: String, opensAs expected: Adjustments) async throws {
        let library = TestLibrary()
        try FileManager.default.createDirectory(at: library.folder, withIntermediateDirectories: true)
        try TestPhoto.jpeg.write(to: library.folder.appending(path: "\(Self.id).jpg"))
        try Data(index.utf8).write(to: library.folder.appending(path: StoredFileName.libraryIndex))
        let id = try #require(UUID(uuidString: Self.id))

        #expect(library.store.lastError == nil)
        #expect(library.store.photo(id)?.adjustments == expected)
        #expect(library.store.photo(id)?.isEdited == true)

        try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg")
        let reopened = library.reopened()
        #expect(reopened.lastError == nil)
        #expect(reopened.photos.count == 2)
        #expect(reopened.photo(id)?.adjustments == expected)
    }

    /// The settings all the indexes share, with every later setting at the value that prints as before it existed.
    private static var sharedSettings: Adjustments {
        var a = Adjustments()
        (a.exposure, a.warmth, a.tint, a.color) = (0.5, 0.2, -0.1, 0.3)
        (a.highlights, a.shadows, a.grain, a.halation) = (0.4, -0.2, 0.25, 0.6)
        (a.process, a.backing, a.stock, a.seed, a.whiteBalance) = (.film, .remJet, .standard, 428, nil)
        (a.ratingStops, a.highlightEnergyStops, a.scanToning) = (0, 0, 0)
        (a.lightLeak, a.lightLeakVariation, a.colorMixer, a.printMaterial) = (0, 0, ColorMixer(), .film)
        a.framing = Framing()
        return a
    }
}
