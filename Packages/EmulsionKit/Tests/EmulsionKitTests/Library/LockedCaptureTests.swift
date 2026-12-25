import EmulsionCore
import Foundation
import Testing

@testable import EmulsionKit

@MainActor
struct LockedCaptureTests {
    /// A Lock Screen session's folder with its own library, as the capture extension writes it.
    private final class Session {
        let url = URL.temporaryDirectory.appending(path: "LockedCaptureTests-\(UUID().uuidString)", directoryHint: .isDirectory)

        @MainActor func store(_ library: TestLibrary) -> PhotoStore {
            PhotoStore(folder: url, renderService: library.makeRenderService())
        }

        deinit { try? FileManager.default.removeItem(at: url) }
    }

    @Test func aLockScreenPhotoArrivesWithItsRecipe() async throws {
        let (library, session) = (TestLibrary(), Session())
        let look = try TestLooks.curated(3)
        let settings = library.settings
        settings.recipe = look
        let locked = session.store(library)
        let camera = CameraModel(source: MockCameraSource(), store: locked, settings: settings)
        await camera.start()
        await camera.capture()
        let taken = try #require(camera.lastCapture)

        #expect(await library.store.importLockedCaptures(from: session.url))

        let arrived = try #require(library.store.photo(taken.id))
        #expect(arrived == taken)
        #expect(look.matches(arrived.adjustments))
        #expect(try Data(contentsOf: library.store.url(for: arrived)) == Data(contentsOf: locked.url(for: taken)))
        #expect(library.reopened().photos.map(\.id) == [taken.id])
        await camera.stop()
    }

    @Test func importingASessionTwiceKeepsOneCopyAndLaterEdits() async throws {
        let (library, session) = (TestLibrary(), Session())
        let taken = try await session.store(library).add(TestPhoto.jpeg, fileExtension: "jpg")
        #expect(await library.store.importLockedCaptures(from: session.url))
        var edited = taken.adjustments
        edited.exposure = 1
        library.store.update(taken.id, adjustments: edited)

        #expect(await library.store.importLockedCaptures(from: session.url))

        #expect(library.store.photos.count == 1)
        #expect(library.store.photo(taken.id)?.adjustments.exposure == 1)
    }

    @Test func twoWindowsImportingOneSessionKeepItsPhoto() async throws {
        let (library, session) = (TestLibrary(), Session())
        let taken = try await session.store(library).add(TestPhoto.jpeg, fileExtension: "jpg")

        let (store, folder) = (library.store, session.url)
        async let first = store.importLockedCaptures(from: folder)
        async let second = store.importLockedCaptures(from: folder)

        #expect(await [first, second].count { $0 } == 1)
        withExtendedLifetime(session) {}
        #expect(library.store.photos.map(\.id) == [taken.id])
        #expect(FileManager.default.fileExists(atPath: library.store.url(for: taken).path(percentEncoded: false)))
    }

    @Test func aDeletedPhotoStaysDeletedWhenItsSessionIsOfferedAgain() async throws {
        let (library, session) = (TestLibrary(), Session())
        let taken = try await session.store(library).add(TestPhoto.jpeg, fileExtension: "jpg")
        #expect(await library.store.importLockedCaptures(from: session.url))
        await library.store.delete(taken.id)

        #expect(await library.reopened().importLockedCaptures(from: session.url))
        #expect(library.reopened().photos.isEmpty)

        library.store.forgetLockedCaptures(from: session.url)
        #expect(await library.store.importLockedCaptures(from: session.url))
        #expect(library.store.photos.map(\.id) == [taken.id])
    }

    @Test func aPhotoImportedBeforeTheListWasWrittenAlsoStaysDeleted() async throws {
        let (library, session) = (TestLibrary(), Session())
        let taken = try await session.store(library).add(TestPhoto.jpeg, fileExtension: "jpg")
        #expect(await library.store.importLockedCaptures(from: session.url))
        // As if the app was ended between saving the library and the list.
        try FileManager.default.removeItem(at: library.store.folder.appending(path: StoredFileName.importedLockedCaptures))
        #expect(await library.store.importLockedCaptures(from: session.url))

        await library.store.delete(taken.id)

        #expect(await library.store.importLockedCaptures(from: session.url))
        #expect(library.store.photos.isEmpty)
    }

    @Test func aSessionIsKeptWhenItsImportCannotBeRemembered() async throws {
        let (library, session) = (TestLibrary(), Session())
        let taken = try await session.store(library).add(TestPhoto.jpeg, fileExtension: "jpg")
        let list = library.store.folder.appending(path: StoredFileName.importedLockedCaptures)
        try FileManager.default.createDirectory(at: list, withIntermediateDirectories: false)

        #expect(await library.store.importLockedCaptures(from: session.url) == false)

        try FileManager.default.removeItem(at: list)
        #expect(await library.store.importLockedCaptures(from: session.url))
        #expect(library.store.photos.map(\.id) == [taken.id])
    }

    @Test func whatAnInterruptedImportLeftBehindIsRemoved() async throws {
        let (library, session) = (TestLibrary(), Session())
        _ = try await session.store(library).add(TestPhoto.jpeg, fileExtension: "jpg")
        let staging = library.store.folder.appending(path: StoredFileName.lockedCaptureStaging, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false)
        try TestPhoto.jpeg.write(to: staging.appending(path: "\(UUID().uuidString).jpg"))

        #expect(await library.store.importLockedCaptures(from: session.url))

        #expect(!FileManager.default.fileExists(atPath: staging.path(percentEncoded: false)))
        #expect(library.reopened().photos.count == 1)
    }

    @Test func aSessionWhoseIndexCannotBeReadIsKept() async throws {
        let (library, session) = (TestLibrary(), Session())
        _ = try await session.store(library).add(TestPhoto.jpeg, fileExtension: "jpg")
        let index = session.url.appending(path: StoredFileName.libraryIndex)
        let saved = try Data(contentsOf: index)
        try FileManager.default.removeItem(at: index)
        try FileManager.default.createDirectory(at: index, withIntermediateDirectories: false)

        #expect(await library.store.importLockedCaptures(from: session.url) == false)
        #expect(library.store.photos.isEmpty)
        #expect(library.store.lastError == .lockedCaptureImportFailed)
        library.store.lastError = nil
        #expect(await library.store.importLockedCaptures(from: session.url) == false)
        #expect(library.store.lastError == nil, "Told once, though it's tried often")

        try FileManager.default.removeItem(at: index)
        try saved.write(to: index)
        #expect(await library.store.importLockedCaptures(from: session.url))
        #expect(library.store.photos.count == 1)
    }

    @Test func aCancelledImportIsNotAnError() async throws {
        let (library, session) = (TestLibrary(), Session())
        _ = try await session.store(library).add(TestPhoto.jpeg, fileExtension: "jpg")
        let (store, folder) = (library.store, session.url)

        let cancelled = Task { await store.importLockedCaptures(from: folder) }
        cancelled.cancel()

        #expect(await cancelled.value == false)
        #expect(store.lastError == nil && store.photos.isEmpty)
        #expect(await store.importLockedCaptures(from: session.url))
        #expect(store.photos.count == 1)
    }

    @Test func aLockScreenPhotoTakenLaterIsTheLatest() async throws {
        let (library, session) = (TestLibrary(), Session())
        let camera = CameraModel(source: MockCameraSource(), store: library.store, settings: library.settings)
        await camera.start()
        await camera.capture()
        let taken = try #require(camera.lastCapture)
        #expect(camera.latestPhoto?.id == taken.id)
        let locked = try await session.store(library).add(TestPhoto.jpeg, fileExtension: "jpg")

        #expect(await library.store.importLockedCaptures(from: session.url))
        #expect(camera.latestPhoto?.id == locked.id)

        await library.store.delete([locked.id, taken.id])
        #expect(camera.latestPhoto == nil)
        await camera.stop()
    }

    @Test func photosJoinTheLibraryInTheOrderTheyWereTaken() async throws {
        let (library, session) = (TestLibrary(), Session())
        let before = try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg")
        let locked = session.store(library)
        let first = try await locked.add(TestPhoto.jpeg, fileExtension: "jpg")
        let second = try await locked.add(TestPhoto.jpeg, fileExtension: "jpg")
        let after = try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg")

        #expect(await library.store.importLockedCaptures(from: session.url))

        #expect(library.store.photos.map(\.id) == [after.id, second.id, first.id, before.id])
    }

    @Test func anOriginalWhoseRecordWasNeverWrittenIsStillImported() async throws {
        let (library, session) = (TestLibrary(), Session())
        let locked = session.store(library)
        let recorded = try await locked.add(TestPhoto.jpeg, fileExtension: "jpg")
        let orphan = UUID()
        try TestPhoto.jpeg.write(to: session.url.appending(path: "\(orphan.uuidString).jpg"))

        #expect(await library.store.importLockedCaptures(from: session.url))

        #expect(Set(library.store.photos.map(\.id)) == [recorded.id, orphan])
    }

    @Test func aFailedImportReportsItAndLeavesNoCopies() async throws {
        let (library, session) = (TestLibrary(), Session())
        _ = try await library.addPhotos(1)
        let taken = try await session.store(library).add(TestPhoto.jpeg, fileExtension: "jpg")
        try library.blockIndexWrites()

        #expect(await library.store.importLockedCaptures(from: session.url) == false)

        #expect(library.store.lastError == .lockedCaptureImportFailed)
        #expect(library.store.photo(taken.id) == nil)
        #expect(!FileManager.default.fileExists(atPath: library.store.url(for: taken).path(percentEncoded: false)))
        #expect(FileManager.default.fileExists(atPath: session.url.appending(path: taken.fileName).path(percentEncoded: false)))
    }

    @Test func aSessionWithoutPhotosIsDone() async {
        let (library, session) = (TestLibrary(), Session())

        #expect(await library.store.importLockedCaptures(from: session.url))
        #expect(library.store.photos.isEmpty && library.store.lastError == nil)
    }

    @Test func cameraSettingsReachTheLockScreenCamera() throws {
        let (app, lockScreen) = (TestLibrary(), TestLibrary())
        app.settings.recipe = try TestLooks.curated(3)
        app.settings.resolution = .full

        let handedOver = try #require(app.settings.lockedCapture.encoded())
        lockScreen.settings.apply(try #require(LockedCaptureSettings(encoded: handedOver)))

        #expect(lockScreen.settings.recipe == app.settings.recipe)
        #expect(lockScreen.settings.resolution == .full)
    }

    @Test func aRecipeTooLargeToHandOverIsLeftOut() throws {
        let library = TestLibrary()
        let accents = String(repeating: "\u{0301}", count: 2_000)
        library.settings.recipe = try Recipe(name: "e" + accents, adjustments: Adjustments())

        #expect(library.settings.lockedCapture.encoded() == nil)
        #expect(LockedCaptureSettings(encoded: Data("no".utf8)) == nil)
    }
}
