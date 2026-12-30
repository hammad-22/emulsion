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

    @Test func failedWriteDoesNotPublishEdits() async throws {
        let library = TestLibrary()
        let photos = try await library.addPhotos(2)
        try library.blockIndexWrites()
        let result = await PhotoBatch.apply(CuratedLooks.recipes[1]).run(
            on: Set(photos.map(\.id)), in: library.store, settings: library.settings
        ) { _ in }
        #expect(result.failed == 2 && result.succeeded == 0)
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
