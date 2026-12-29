import EmulsionCore
import Foundation
import Testing

@testable import EmulsionKit

@MainActor
struct AppSettingsTests {
    @Test func cameraRecipeReadsBackWholeOnceNoSavedLookHasIt() throws {
        let library = TestLibrary()
        #expect(library.settings.recipe == CuratedLooks.recipes.first, "Everyday until one is chosen")

        let saved = try Recipe(name: "Saved Look", adjustments: TestLooks.curated(3).adjustments)
        library.settings.recipe = saved

        #expect(library.reopenedSettings().recipe == saved)
    }

    /// Tungsten 800 became Cinema (MOV-92).
    @Test func cameraRecipeSavedUnderACuratedLooksOldNameShowsTheNewOne() throws {
        let library = TestLibrary()
        let cinema = try #require(CuratedLooks.recipes.first { $0.name == "Cinema" })
        var tuned = cinema.adjustments
        tuned.grain = 0.1
        library.settings.recipe = try Recipe(id: cinema.id, name: "Tungsten 800", summary: cinema.summary, adjustments: tuned)

        let reopened = library.reopenedSettings().recipe

        #expect(reopened.id == cinema.id && reopened.name == "Cinema" && reopened.adjustments == tuned)
    }

    @Test func unreadableCameraRecipeFallsBackToEveryday() throws {
        let library = TestLibrary()
        library.settingsDefaults.set(Data("not a recipe".utf8), forKey: "cameraRecipe")

        #expect(library.reopenedSettings().recipe == CuratedLooks.recipes.first)
    }

    @Test func captureFormatIsAutomaticUntilChosenThenPersists() {
        let library = TestLibrary()
        #expect(library.settings.captureFormat == .automatic)

        library.settings.captureFormat = .both

        #expect(library.reopenedSettings().captureFormat == .both)
        #expect(library.settingsDefaults.string(forKey: "captureFormat") == "both")
    }

    @Test func contactSheetIsOffUntilChosenThenPersists() {
        let library = TestLibrary()
        #expect(!library.settings.showsContactSheet)

        library.settings.showsContactSheet = true

        #expect(library.reopenedSettings().showsContactSheet)
    }

    @Test func unknownCaptureFormatFallsBackToAutomatic() {
        let library = TestLibrary()
        library.settingsDefaults.set("film", forKey: "captureFormat")

        #expect(library.reopenedSettings().captureFormat == .automatic)
    }

    @Test func autoSaveStaysOnOnlyWithAccessToPhotos() async throws {
        let library = TestLibrary()
        #expect(!library.settings.autoSave)

        await #expect(throws: PhotoLibrarySaver.Failure.denied) {
            try await library.settings.turnOnAutoSave { throw PhotoLibrarySaver.Failure.denied }
        }
        #expect(!library.reopenedSettings().autoSave)

        try await library.settings.turnOnAutoSave {}
        #expect(library.reopenedSettings().autoSave)
        library.settings.turnOffAutoSave()
        #expect(!library.reopenedSettings().autoSave)
    }

    @Test func includeLocationOnExportIsOffByDefaultAndPersists() {
        let library = TestLibrary()
        #expect(!library.settings.includeLocationOnExport)

        library.settings.includeLocationOnExport = true

        #expect(library.reopenedSettings().includeLocationOnExport)
        #expect(library.settingsDefaults.bool(forKey: "includeLocationOnExport"))
    }
}

@MainActor
struct HighlightSettingsTests {
    @Test func darkFramesAndMeasuredRendersStartOff() {
        let library = TestLibrary()

        #expect(library.settings.highlightBracket == .off)
        #expect(!library.settings.rendersMeasuredHighlights)
        #expect(!library.renderService.rendersMeasuredHighlights)
    }

    @Test func bothSettingsReadBackAndReachTheRenderService() {
        let library = TestLibrary()
        var bracket = HighlightBracket.twoFrames
        bracket.mode = .singleShots

        library.settings.highlightBracket = bracket
        library.settings.rendersMeasuredHighlights = true

        #expect(library.renderService.rendersMeasuredHighlights)
        let reopened = library.reopenedSettings()
        #expect(reopened.highlightBracket == bracket && reopened.rendersMeasuredHighlights)
    }

    @Test func anUnreadableBracketReadsAsOff() {
        let library = TestLibrary()
        library.settingsDefaults.set(Data("no".utf8), forKey: "highlightBracket")

        #expect(library.reopenedSettings().highlightBracket == .off)
    }
}
