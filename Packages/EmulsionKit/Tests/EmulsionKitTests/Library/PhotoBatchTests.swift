import EmulsionCore
import Foundation
import ImageIO
import Testing

@testable import EmulsionKit

@MainActor
struct PhotoBatchTests {
    @Test func pasteKeepsEachDestinationsGrainAndWhiteBalanceAcrossRelaunch() async throws {
        let library = TestLibrary()
        let photos = try await library.addPhotos(3)
        var source = photos[0].adjustments
        source.exposure = 1.5
        source.grain = 0.7
        let recipe = try Recipe(name: "Copied", adjustments: source)
        var first = photos[1].adjustments
        first.whiteBalance = CameraWhiteBalance(temperature: 4500, tint: 5)
        library.store.update(photos[1].id, adjustments: first)

        let result = await PhotoBatch.apply(recipe).run(
            on: [photos[1].id, photos[2].id], in: library.store, settings: library.settings
        ) { _ in }

        #expect(result.succeeded == 2 && result.failed == 0)
        let reopened = library.reopened()
        #expect(reopened.photo(photos[0].id) == photos[0])
        #expect(first.seed != photos[2].adjustments.seed)
        for photo in photos.dropFirst() {
            let edit = try #require(reopened.photo(photo.id)?.adjustments)
            #expect(edit.exposure == source.exposure && edit.grain == source.grain)
            #expect(edit.seed == photo.adjustments.seed)
            #expect(edit.whiteBalance == (photo.id == photos[1].id ? first.whiteBalance : nil))
        }
    }

    @Test(arguments: [false, true])
    func applyAndUndoKeepEachPhotosFraming(pasting: Bool) async throws {
        let library = TestLibrary()
        let photos = try await library.addPhotos(3)
        for (index, photo) in photos.enumerated() {
            var edit = photo.adjustments
            edit.framing.crop = .init(centerX: 0.4 + 0.1 * Double(index), width: 0.6, height: 0.7)
            edit.framing.isFlipped = index == 1
            edit.framing.quarterTurns = index
            edit.framing.straightenDegrees = Double(index) * 5 - 7
            edit.exposure = Double(index)
            library.store.update(photo.id, adjustments: edit)
        }
        let original = library.store.photos
        let source = try #require(library.store.photo(photos[0].id))
        let look = try pasting ? Recipe(name: "Copied", adjustments: source.adjustments) : CuratedLooks.recipes[1]
        let targets = Set(photos.dropFirst().map(\.id))
        let result = await PhotoBatch.apply(look).run(on: targets, in: library.store, settings: library.settings) { _ in }
        let applied = library.reopened()
        for photo in original where targets.contains(photo.id) {
            let edit = try #require(applied.photo(photo.id)?.adjustments)
            #expect(edit.framing == photo.adjustments.framing)
            #expect(edit.exposure == look.adjustments.exposure)
            #expect(edit != photo.adjustments)
        }
        let undo = try #require(result.undo)
        try undo.restore(in: library.store)
        #expect(library.reopened().photos == original)
    }

    @Test func undoRestoresDifferentEditsTogetherAcrossRelaunch() async throws {
        let library = TestLibrary()
        let photos = try await library.addPhotos(2)
        for (index, photo) in photos.enumerated() {
            var edit = photo.adjustments
            edit.exposure = Double(index) - 0.5
            edit.grain = Double(index)
            library.store.update(photo.id, adjustments: edit)
        }
        let original = library.store.photos
        let result = await PhotoBatch.apply(CuratedLooks.recipes[1]).run(
            on: Set(photos.map(\.id)), in: library.store, settings: library.settings
        ) { _ in }
        #expect(library.reopened().photos != original)
        let undo = try #require(result.undo)
        try undo.restore(in: library.store)
        #expect(library.store.photos == original)
        #expect(library.reopened().photos == original)
    }

    @Test func undoSkipsMissingAndSubsequentlyEditedPhotos() async throws {
        let library = TestLibrary()
        let photos = try await library.addPhotos(3)
        let result = await PhotoBatch.apply(CuratedLooks.recipes[1]).run(
            on: Set(photos.map(\.id)), in: library.store, settings: library.settings
        ) { _ in }
        let undo = try #require(result.undo)
        await library.store.delete(photos[0].id)
        var newer = photos[1].adjustments
        newer.exposure = 2
        library.store.update(photos[1].id, adjustments: newer)
        try undo.restore(in: library.store)
        let reopened = library.reopened()
        #expect(reopened.photo(photos[0].id) == nil)
        #expect(reopened.photo(photos[1].id)?.adjustments == newer)
        #expect(reopened.photo(photos[2].id)?.adjustments == photos[2].adjustments)
    }

    @Test func failedUndoKeepsAllAppliedEdits() async throws {
        let library = TestLibrary()
        let photos = try await library.addPhotos(2)
        let result = await PhotoBatch.apply(CuratedLooks.recipes[1]).run(
            on: Set(photos.map(\.id)), in: library.store, settings: library.settings
        ) { _ in }
        let undo = try #require(result.undo)
        let applied = library.store.photos
        try library.blockIndexWrites()
        #expect(throws: EmulsionError.librarySaveFailed) { try undo.restore(in: library.store) }
        #expect(library.store.photos == applied)
    }

    @Test func failedWriteDoesNotPublishEdits() async throws {
        let library = TestLibrary()
        let photos = try await library.addPhotos(2)
        try library.blockIndexWrites()
        let result = await PhotoBatch.apply(CuratedLooks.recipes[1]).run(
            on: Set(photos.map(\.id)), in: library.store, settings: library.settings
        ) { _ in }
        #expect(result.failed == 2 && result.succeeded == 0)
        #expect(result.undo == nil)
        #expect(result.errorToReport as? EmulsionError == .librarySaveFailed)
        #expect(library.store.photos == photos.reversed())
    }

    @Test(arguments: [false, true])
    func shareKeepsDistinctFilesAndRespectsLocation(includeLocation: Bool) async throws {
        let library = TestLibrary()
        library.settings.format = .jpeg
        library.settings.includeLocationOnExport = includeLocation
        for _ in 0..<2 { _ = try await library.store.add(TestPhoto.located(), fileExtension: "jpg") }
        let result = await PhotoBatch.share.run(
            on: Set(library.store.photos.map(\.id)), in: library.store, settings: library.settings
        ) { _ in }
        #expect(result.succeeded == 2 && result.failed == 0)
        #expect(Set(result.files.map(\.lastPathComponent)).count == 2)
        for file in result.files {
            let properties = try TestPhoto.properties(of: Data(contentsOf: file))
            #expect((properties[kCGImagePropertyGPSDictionary] != nil) == includeLocation)
            #expect(file.pathExtension == "jpeg")
        }
    }

    @Test func deniedOnceFailsTheSelection() async throws {
        let library = TestLibrary()
        let photos = try await library.addPhotos(2)
        var requests = 0
        let result = await PhotoBatch.save.run(
            on: Set(photos.map(\.id)), in: library.store, settings: library.settings, progress: { _ in },
            authorize: {
                requests += 1
                throw PhotoLibrarySaver.Failure.denied
            }, save: { _ in Issue.record("Unexpected save") }
        )
        #expect(requests == 1)
        #expect(result.failed == 2 && result.succeeded == 0)
        #expect(result.errorToReport?.isPhotosAccessDenied == true)
    }

    @Test func denialAfterAWriteFailureStillOffersSettingsAndStops() async throws {
        let library = TestLibrary()
        library.settings.format = .jpeg
        let photos = try await library.addPhotos(3)
        var attempted = 0
        let result = await PhotoBatch.save.run(
            on: Set(photos.map(\.id)), in: library.store, settings: library.settings, progress: { _ in }, authorize: {},
            save: { _ in
                attempted += 1
                if attempted == 1 { throw CocoaError(.fileWriteOutOfSpace) }
                throw PhotoLibrarySaver.Failure.denied
            })
        #expect(attempted == 2)
        #expect(result.failed == 3)
        #expect(result.errorToReport?.isPhotosAccessDenied == true)
    }

    @Test func twentySavesWaitForEachWriteAndContinueAfterFailure() async throws {
        let library = TestLibrary()
        library.settings.format = .jpeg
        let photos = try await library.addPhotos(20)
        var active = 0
        var finished = [Int]()
        let result = await PhotoBatch.save.run(
            on: Set(photos.map(\.id)), in: library.store, settings: library.settings,
            progress: { finished.append($0) }, authorize: {},
            save: { _ in
                active += 1
                defer { active -= 1 }
                await Task.yield()
                #expect(active == 1)
                if finished.count == 2 { throw CocoaError(.fileWriteOutOfSpace) }
            })
        #expect(finished == Array(1...20))
        #expect(result.succeeded == 19 && result.failed == 1)
        #expect(result.files.isEmpty)
    }

    @Test func cancellationKeepsTheCompletedSaveAndDoesNotStartAnother() async throws {
        let library = TestLibrary()
        library.settings.format = .jpeg
        let photos = try await library.addPhotos(3)
        let task = Task {
            await PhotoBatch.save.run(
                on: Set(photos.map(\.id)), in: library.store, settings: library.settings, progress: { _ in }, authorize: {},
                save: { _ in withUnsafeCurrentTask { $0?.cancel() } }
            )
        }
        let result = await task.value
        #expect(result.succeeded == 1 && result.failed == 0)
    }
}
