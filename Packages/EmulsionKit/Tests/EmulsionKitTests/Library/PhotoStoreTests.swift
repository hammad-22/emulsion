import EmulsionCore
import Foundation
import Testing

@testable import EmulsionKit

@MainActor
struct PhotoStoreTests {
    @Test func aCancelledImportDoesNotPublishOrLeaveAnOriginal() async throws {
        let library = TestLibrary()
        let task = Task { @MainActor in
            withUnsafeCurrentTask { $0?.cancel() }
            return try await library.store.add(TestPhoto.jpeg)
        }
        do {
            _ = try await task.value
            Issue.record("A cancelled import succeeded")
        } catch is CancellationError {
        }
        #expect(library.store.photos.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: library.folder.path).isEmpty)
    }

    /// Tokyo's clock on 4 May is still on 3 May in the Americas.
    @Test func anImportIsDescribedByTheClockWhereItWasTaken() async throws {
        let library = TestLibrary()
        let before = Date.now
        let photo = try await library.store.add(TestPhoto.located(taken: "2019:05:04 08:00:00", offset: "+09:00"))
        let day = Date.FormatStyle(locale: Locale(identifier: "en_US_POSIX"), timeZone: .gmt).day().month().year()

        #expect(photo.dateTaken(day) == "May 4, 2019")
        #expect(library.reopened().photo(photo.id)?.dateTaken(day) == "May 4, 2019")
        #expect(photo.created >= before, "rolls follow when a photo joined the library")
    }

    @Test func anImportWithoutACaptureDateUsesWhenItJoined() async throws {
        let library = TestLibrary()
        let photo = try await library.store.add(TestPhoto.jpeg)
        #expect(photo.dateTaken(.dateTime) == photo.created.formatted(.dateTime))
    }

    @Test func deleteForgetsCachedPreviews() async throws {
        let library = TestLibrary()
        let store = library.store
        let photo = try await store.add(TestPhoto.jpeg, fileExtension: "JPG")
        _ = try await library.renderService.image(store.url(for: photo), photo.adjustments, maxDimension: 512)
        let beforeDelete = await library.renderService.cachedPreviewKeys
        #expect(beforeDelete.count == 1)

        await store.delete(photo.id)

        let afterDelete = await library.renderService.cachedPreviewKeys
        #expect(afterDelete.isEmpty)
        #expect(store.photos.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: store.url(for: photo).path))
    }

    @Test func deletingASelectionRemovesOnlyThosePhotos() async throws {
        let library = TestLibrary()
        let photos = try await library.addPhotos(3)

        await library.store.delete([photos[0].id, photos[2].id])

        #expect(library.reopened().photos.map(\.id) == [photos[1].id])
        #expect(!FileManager.default.fileExists(atPath: library.store.url(for: photos[0]).path(percentEncoded: false)))
    }

    /// The library shows the photos gone at once, so their files must be too: the app can be closed while the renderer is busy.
    @Test func deletingASelectionRemovesEveryFileBeforeWaitingForTheRenderer() async throws {
        let library = TestLibrary()
        let photos = try await library.addPhotos(3)
        let store = library.store

        let deletion = Task { await store.delete(photos.map(\.id)) }
        while !store.photos.isEmpty { await Task.yield() }

        #expect(try library.storedFileNames == [StoredFileName.libraryIndex])
        await deletion.value
    }

    @Test func anImportCutShortLeavesNothingAfterARelaunch() async throws {
        let library = TestLibrary()
        let photo = try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg")
        let staging = library.folder.appending(path: "\(StoredFileName.importStagingPrefix)\(UUID())", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false)
        try TestPhoto.jpeg.write(to: staging.appending(path: "\(UUID()).jpg"))

        #expect(library.reopened().photos.map(\.id) == [photo.id])
        #expect(try Set(library.storedFileNames) == [StoredFileName.libraryIndex, photo.fileName])
    }

    @Test func changingTheEditLeavesTheOriginalUntouched() async throws {
        let library = TestLibrary()
        let photo = try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg", look: TestLooks.curated(3).adjustments)
        let original = try Data(contentsOf: library.store.url(for: photo))
        #expect(original == TestPhoto.jpeg)

        var cool = try TestLooks.curated(2).adjustments
        cool.seed = photo.adjustments.seed
        library.store.update(photo.id, adjustments: cool)

        #expect(library.store.photo(photo.id)?.adjustments == cool)
        #expect(try Data(contentsOf: library.store.url(for: photo)) == original)
    }

    @Test func editsPersistAcrossLaunches() async throws {
        let library = TestLibrary()
        let photo = try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg")
        var edit = photo.adjustments
        edit.exposure = 1
        library.store.update(photo.id, adjustments: edit)

        let reopened = library.reopened()

        #expect(reopened.photos.map(\.id) == [photo.id])
        #expect(reopened.photo(photo.id)?.adjustments.exposure == 1)
        #expect(reopened.photo(photo.id)?.isRAW == false)
    }

    @Test func importNamesTheFileAfterWhatItIs() async throws {
        let library = TestLibrary()
        #expect(try await library.store.add(TestPhoto.jpeg).fileName.hasSuffix(".jpeg"))
        await #expect(throws: EmulsionError.unsupportedPhoto) { try await library.store.add(Data("not an image".utf8)) }
    }

    @Test func grainSeedsAreWholeNumbersInTheKernelsRange() {
        // Fixed IDs that differ in their first three bytes, the ones the seed reads: 500 random IDs share one of the
        // 2^23 seeds in about 1.5% of runs (the birthday bound), which failed this test now and then (MOV-166).
        let ids: [UUID] = (0..<500).map { index in
            let first = UInt8(index >> 8)
            let second = UInt8(index & 0xFF)
            let third = UInt8((index * 37) & 0xFF)
            let bytes: uuid_t = (first, second, third, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
            return UUID(uuid: bytes)
        }
        let seeds: [Double] = ids.map { Adjustments.defaults(for: $0).seed }
        let range: Range<Double> = 0..<Double(Adjustments.grainSeedCount)
        for seed in seeds {
            #expect(range.contains(seed))
            #expect(seed.rounded() == seed)
            #expect(Double(Float(seed)) == seed)
        }
        #expect(Set(seeds).count == seeds.count, "500 photos, 500 different grain patterns")
        let random: [Double] = (0..<500).map { _ in Adjustments.defaults(for: UUID()).seed }
        #expect(Set(random).count >= random.count - 3, "random IDs collide at most by the birthday bound")
    }

    /// With 1024 seeds two photos in a 100-photo library shared a grain pattern about 99% of the time; IDs that agree in
    /// their first two bytes (the old seed) now differ.
    @Test func photosThatSharedASeedNowDiffer() throws {
        let a = try #require(UUID(uuidString: "12340000-0000-0000-0000-000000000000"))
        let b = try #require(UUID(uuidString: "12340200-0000-0000-0000-000000000000"))
        #expect(Adjustments.defaults(for: a).seed != Adjustments.defaults(for: b).seed)
    }

    /// Libraries saved before 23-bit seeds hold seeds below 1024 (the first ID byte × 4 + the second's last two bits);
    /// such a photo keeps its seed and isn't marked edited, and a new import still gets a 23-bit seed.
    @Test func aPhotoSavedWithAnOlderSeedIsNotEdited() throws {
        let json = #"{"id":"12340000-0000-0000-0000-000000000000","fileName":"a.jpg","adjustments":{"seed":72}}"#
        let record = try JSONDecoder().decode(PhotoRecord.self, from: Data(json.utf8))
        #expect(record.adjustments.seed == 72)
        #expect(!record.isEdited)
        #expect(Adjustments.defaults(for: record.id).seed == 0x12_3400)
    }

    /// Samples now appear only as library photos (the empty library's prints are gone, #79), so each gets its photo's
    /// own grain seed.
    @Test func importedSamplesEachHaveTheirOwnGrain() async throws {
        let library = TestLibrary()
        try await library.store.addSamples()
        let seeds: [Double] = library.store.photos.map(\.adjustments.seed)
        #expect(seeds.count == PhotoStore.sampleURLs.count)
        #expect(Set(seeds).count == seeds.count)
    }

    @Test func samplesImportAndRender() async throws {
        let library = TestLibrary()
        try await library.store.addSamples()

        #expect(library.store.photos.count == 3)
        #expect(library.reopened().photos.count == 3, "one index write covers the whole batch")
        for photo in library.store.photos {
            let image = try await library.renderService.image(library.store.url(for: photo), photo.adjustments, maxDimension: 300)
            #expect(max(image.width, image.height) == 512, "300 px rounds up to the 512 px step")
        }
    }
}
