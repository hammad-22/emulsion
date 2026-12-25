import EmulsionCore
import Foundation
import Testing

@testable import EmulsionKit

/// Serialized for the same reason as `RenderServiceHighlightEnergyTests`: its captures and measurements are heavy.
@MainActor @Suite(.serialized, .timeLimit(.minutes(10)))
struct HighlightMapStorageTests {
    #if os(macOS)
        nonisolated static let isMac = true
    #else
        nonisolated static let isMac = false
    #endif

    @Test func aCaptureStoresOnlyItsMapBesideTheOriginal() async throws {
        let library = TestLibrary()

        let photo = try await library.captureWithDarkFrames()

        let map = try #require(photo.highlightMapFileName)
        #expect(map == "\(photo.fileName).highlights")
        #expect(try library.storedFileNames == [photo.fileName, map, StoredFileName.libraryIndex], "no dark frame on disk")
        #expect(try Data(contentsOf: library.store.url(for: photo)) == HighlightCaptures.main, "the original is untouched")
        let stored = try HighlightEnergyMap(encoded: Data(contentsOf: try #require(library.store.highlightMapURL(for: photo))))
        #expect(stored.source == .darkFrame)
        #expect(photo.highlightMeasurement?.darkFrames.count == 2 && photo.highlightMeasurementFailure == nil)
        #expect(photo.highlightCapture?.frames.count == 2)
    }

    @Test func theReportsSurviveARelaunch() async throws {
        let library = TestLibrary()
        let photo = try await library.captureWithDarkFrames()

        let reopened = try #require(library.reopened().photo(photo.id))

        #expect(reopened == photo)
        #expect(reopened.highlightMeasurement != nil && reopened.highlightCapture != nil)
    }

    @Test func deletingAPhotoDeletesItsMap() async throws {
        let library = TestLibrary()
        let photo = try await library.captureWithDarkFrames()
        let map = try #require(library.store.highlightMapURL(for: photo))

        await library.store.delete(photo.id)

        #expect(!FileManager.default.fileExists(atPath: map.path(percentEncoded: false)))
        #expect(try library.storedFileNames == [StoredFileName.libraryIndex])
    }

    @Test func anIndexWithoutTheFieldsOrWithUnreadableOnesStillLoads() async throws {
        let library = TestLibrary()
        let photo = try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg")
        let index = #"""
            [{"id": "\#(photo.id)", "fileName": "\#(photo.fileName)"},
             {"id": "\#(UUID())", "fileName": "missing.jpg"}]
            """#
        try Data(index.utf8).write(to: library.store.indexURL)
        #expect(library.reopened().photo(photo.id)?.highlightCapture == nil)

        let damaged = #"""
            [{"id": "\#(photo.id)", "fileName": "\#(photo.fileName)", "highlightCapture": 3,
              "highlightMeasurement": {"source": "nowhere"}, "highlightMapFileName": [], "highlightMeasurementFailure": 1}]
            """#
        try Data(damaged.utf8).write(to: library.store.indexURL)
        let reopened = library.reopened()

        let record = try #require(reopened.photo(photo.id))
        #expect(record.highlightCapture == nil && record.highlightMeasurement == nil && record.highlightMapFileName == nil)
        #expect(reopened.lastError == nil)
    }

    @Test func anUnreadableMapRendersWithoutOne() async throws {
        let library = TestLibrary()
        let photo = try await library.captureWithDarkFrames()
        let url = library.store.url(for: photo)
        try Data("not a map".utf8).write(to: try #require(library.store.highlightMapURL(for: photo)))
        let reopened = library.reopened()
        let look = try TestLooks.curated(3).adjustments
        reopened.renderService.rendersMeasuredHighlights = true

        let rendered = try await reopened.renderService.image(url, look, maxDimension: 600)
        let plain = try await TestLibrary().renderService.image(url, look, maxDimension: 600)

        #expect(await reopened.renderService.highlightMap(url) == nil)
        #expect(TestPixels.rgba(rendered) == TestPixels.rgba(plain))
    }

    /// The Simulator's encoders write no gain map the engine reads (Core Image's HEIC measured none, ImageIO's JPEG
    /// fixture fails to encode), so the import path is checked on the Mac.
    @Test(.enabled(if: Self.isMac)) func anImportWithAGainMapGetsAMap() async throws {
        let library = TestLibrary()
        library.settings.rendersMeasuredHighlights = true
        let data = try #require(HighlightCaptures.gainMapStill)

        let added = try await library.store.add(data)
        await library.store.highlightMeasurement(of: added.id)?.value

        let photo = try #require(library.store.photo(added.id))
        #expect(photo.highlightMeasurement?.source == .gainMap, "\(photo.highlightMeasurementFailure ?? "no failure recorded")")
        #expect(await library.renderService.highlightMap(library.store.url(for: photo))?.source == .gainMap)
    }

    /// Measuring is two full-size decodes on the render actor: not worth it while renders don't use maps.
    @Test func withRendersOffAnImportStartsNoMeasurement() async throws {
        let library = TestLibrary()
        #expect(!library.settings.rendersMeasuredHighlights)

        let added = try await library.store.add(try #require(HighlightCaptures.gainMapStill))

        #expect(library.store.highlightMeasurement(of: added.id) == nil)
        #expect(library.store.photo(added.id)?.highlightMapFileName == nil)
    }

    @Test(.enabled(if: Self.isMac)) func turningRendersOnMeasuresAnImportWhenItIsOpened() async throws {
        let library = TestLibrary()
        let added = try await library.store.add(try #require(HighlightCaptures.gainMapStill))
        library.settings.rendersMeasuredHighlights = true

        let session = EditSession(photo: added, store: library.store)
        let measurement = try #require(library.store.highlightMeasurement(of: added.id))
        await measurement.value
        session.close()

        #expect(library.store.photo(added.id)?.highlightMeasurement?.source == .gainMap)
        #expect(await library.renderService.highlightMap(library.store.url(for: added))?.source == .gainMap)
    }

    /// Measurements run one at a time: a photo opened during another's is measured next, unless it was deleted meanwhile.
    @Test func aPhotoOpenedDuringAnotherMeasurementIsMeasuredNext() async throws {
        let library = TestLibrary()
        let first = try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg")
        let next = try await library.store.add(TestPhoto.detailedJPEG, fileExtension: "jpg")
        let deleted = try await library.store.add(TestPhoto.large, fileExtension: "jpg")
        library.settings.rendersMeasuredHighlights = true
        let turns = MeasurementTurns()
        library.store.highlightMeasurementGate = { await turns.wait() }

        library.store.measureGainMapHighlightsIfNeeded(of: first.id)
        let running = try #require(library.store.highlightMeasurement(of: first.id))
        library.store.measureGainMapHighlightsIfNeeded(of: deleted.id)
        library.store.measureGainMapHighlightsIfNeeded(of: next.id)
        #expect(library.store.highlightMeasurement(of: next.id) == nil, "one at a time")
        await library.store.delete(deleted.id)
        await turns.letOneThrough()
        await running.value

        // The second measurement is held by its own turn, so it is still running here whatever the machine's load.
        let queued = try #require(library.store.highlightMeasurement(of: next.id), "measured once the first finishes")
        #expect(!library.store.gainMapsLookedFor.contains(deleted.id), "not a deleted photo")
        await turns.letOneThrough()
        await queued.value
        #expect(library.store.highlightMeasurements.isEmpty)
    }

    @Test func anImportWithoutAGainMapStoresNothing() async throws {
        let library = TestLibrary()
        library.settings.rendersMeasuredHighlights = true

        let added = try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg")
        await library.store.highlightMeasurement(of: added.id)?.value

        let photo = try #require(library.store.photo(added.id))
        #expect(photo.highlightMapFileName == nil && photo.highlightMeasurementFailure == nil)
        #expect(try library.storedFileNames == [photo.fileName, StoredFileName.libraryIndex])
    }

    /// A map stored as format version 1 (MOV-158) is removed at launch and renders as no map; a capture's dark frames
    /// are gone, so the photo records why it has none.
    @Test func anOutdatedCaptureMapIsRemovedAndRecorded() async throws {
        let library = TestLibrary()
        let photo = try await library.captureWithDarkFrames()
        let url = library.store.url(for: photo)
        let file = try #require(library.store.highlightMapURL(for: photo))
        try Self.markOutdated(file)

        let reopened = library.reopened()
        reopened.renderService.rendersMeasuredHighlights = true
        let record = try #require(reopened.photo(photo.id))
        let look = try TestLooks.curated(3).adjustments
        let rendered = try await reopened.renderService.image(url, look, maxDimension: 600)
        let plain = try await TestLibrary().renderService.image(url, look, maxDimension: 600)

        #expect(record.highlightMapFileName == nil && record.highlightMeasurementFailure == PhotoStore.outdatedDarkFrameMap)
        #expect(!FileManager.default.fileExists(atPath: file.path(percentEncoded: false)))
        #expect(await reopened.renderService.highlightMap(url) == nil)
        #expect(TestPixels.rgba(rendered) == TestPixels.rgba(plain))
        let saved = try #require(library.reopened().photo(photo.id))
        #expect(saved.highlightMapFileName == nil && saved.highlightMeasurementFailure == record.highlightMeasurementFailure)
    }

    /// The index on disk still names the map until the change is saved, so the map stays with it.
    @Test func anOutdatedMapStaysWhenTheIndexCannotBeSaved() async throws {
        let library = TestLibrary()
        let photo = try await library.captureWithDarkFrames()
        let file = try #require(library.store.highlightMapURL(for: photo))
        try Self.markOutdated(file)
        try library.lockIndex(true)
        defer { try? library.lockIndex(false) }

        let reopened = library.reopened()

        #expect(reopened.lastError == .librarySaveFailed)
        #expect(reopened.photo(photo.id)?.highlightMapFileName == file.lastPathComponent)
        #expect(FileManager.default.fileExists(atPath: file.path(percentEncoded: false)))
    }

    /// An outdated gain-map import is measured again when it is opened, through the import's lazy path.
    @Test(.enabled(if: Self.isMac)) func anOutdatedGainMapIsMeasuredAgainWhenOpened() async throws {
        let library = TestLibrary()
        library.settings.rendersMeasuredHighlights = true
        let added = try await library.store.add(try #require(HighlightCaptures.gainMapStill))
        await library.store.highlightMeasurement(of: added.id)?.value
        let file = try #require(library.store.photo(added.id).flatMap(library.store.highlightMapURL(for:)))
        try Self.markOutdated(file)

        let reopened = library.reopened()
        reopened.renderService.rendersMeasuredHighlights = true
        #expect(reopened.photo(added.id)?.highlightMapFileName == nil)
        #expect(reopened.photo(added.id)?.highlightMeasurementFailure == nil)
        let session = EditSession(photo: try #require(reopened.photo(added.id)), store: reopened)
        await reopened.highlightMeasurement(of: added.id)?.value
        session.close()

        let photo = try #require(reopened.photo(added.id))
        #expect(photo.highlightMeasurement?.source == .gainMap && photo.highlightMapFileName != nil)
        #expect(try HighlightEnergyMap(encoded: Data(contentsOf: file)).source == .gainMap)
    }

    /// Rewrites a stored map's format version to 1.
    private static func markOutdated(_ file: URL) throws {
        var data = try Data(contentsOf: file)
        data[4] = 1
        data[5] = 0
        try data.write(to: file)
        #expect(throws: EmulsionError.outdatedHighlightEnergyMap) { try HighlightEnergyMap(encoded: data) }
    }
}

/// Holds each measurement at its start until the test lets exactly one more through, in the order they arrived.
private actor MeasurementTurns {
    private var allowed = 0
    private var arrived = 0
    private var waiting: [(turn: Int, continuation: CheckedContinuation<Void, Never>)] = []

    func wait() async {
        arrived += 1
        let turn = arrived
        guard turn > allowed else { return }
        await withCheckedContinuation { waiting.append((turn, $0)) }
    }

    func letOneThrough() {
        allowed += 1
        let ready = waiting.filter { $0.turn <= allowed }
        waiting.removeAll { $0.turn <= allowed }
        for waiter in ready { waiter.continuation.resume() }
    }
}
