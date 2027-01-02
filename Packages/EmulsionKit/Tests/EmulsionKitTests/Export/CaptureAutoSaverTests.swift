import EmulsionCore
import Foundation
import ImageIO
import Testing

@testable import EmulsionKit

@MainActor
struct CaptureAutoSaverTests {
    /// Stands in for Photos: the test process must never add to the real library.
    private actor Album {
        private(set) var added: [Data] = []
        private(set) var dates: [Date] = []
        private let failure: (any Error)?
        init(failure: (any Error)? = nil) { self.failure = failure }
        func add(_ data: Data, _ date: Date) throws {
            if let failure { throw failure }
            dates.append(date)
            added.append(data)
        }
    }

    /// Holds a developed capture until released, once.
    private struct Hold {
        private let developed = AsyncStream.makeStream(of: Void.self)
        private let release = AsyncStream.makeStream(of: Void.self)

        @MainActor init(_ saver: CaptureAutoSaver) {
            let (developed, release) = (developed.continuation, release.stream)
            saver.developedGate = {
                developed.yield()
                for await _ in release { break }
            }
        }

        func waitUntilDeveloped() async { for await _ in developed.stream { break } }
        /// Later captures aren't held.
        func open() { release.continuation.finish() }
    }

    /// Every saver here comes from this, set to JPEG: the Simulator's HEIC encoder can lock up (`PhotoExportTests.formats`).
    private func saver(
        _ library: TestLibrary, headStart: Duration = .zero, add: @escaping @Sendable (Data, Date) async throws -> Void
    ) -> CaptureAutoSaver {
        library.settings.format = .jpeg
        return CaptureAutoSaver(store: library.store, settings: library.settings, headStart: headStart, addToPhotos: add)
    }

    private func saver(_ library: TestLibrary, _ album: Album) -> CaptureAutoSaver {
        saver(library) { try await album.add($0, $1) }
    }

    private func camera(_ library: TestLibrary, _ saver: CaptureAutoSaver) async -> CameraModel {
        let model = CameraModel(
            source: MockCameraSource(), store: library.store, settings: library.settings, viewfinderRenderer: library.renderService,
            autoSaver: saver
        ).waitingForPhotos()
        await model.start()
        return model
    }

    @Test func aCaptureIsAddedWithItsLookInTheChosenFormat() async throws {
        let library = TestLibrary()
        library.settings.autoSave = true
        library.settings.recipe = try TestLooks.curated(1)
        let album = Album()
        let saver = saver(library, album)
        let model = await camera(library, saver)

        await model.capture()
        await saver.work?.value

        let photo = try #require(model.lastCapture)
        let expected = try await library.renderService.export(library.store.url(for: photo), photo.adjustments, format: .jpeg)
        #expect(await album.added == [expected])
        #expect(await album.dates == [photo.created], "dated when it was taken, however late it develops")
        #expect(library.settings.capturesToSave.isEmpty)
        #expect(saver.error == nil)
    }

    @Test(arguments: [false, true])
    func anAddedCaptureHasItsLocationOnlyWhenChosen(includeLocation: Bool) async throws {
        let library = TestLibrary()
        library.settings.autoSave = true
        library.settings.includeLocationOnExport = includeLocation
        let album = Album()
        let saver = saver(library, album)
        saver.add(try await library.store.add(TestPhoto.located(), fileExtension: "jpg").id)
        await saver.work?.value

        let data = try #require(await album.added.first)
        #expect((try TestPhoto.properties(of: data)[kCGImagePropertyGPSDictionary] != nil) == includeLocation)
    }

    @Test func nothingIsAddedWhileTheSettingIsOff() async {
        let library = TestLibrary()
        let album = Album()
        let saver = saver(library, album)
        let model = await camera(library, saver)

        await model.capture()

        #expect(model.lastCapture != nil)
        #expect(saver.work == nil)
        #expect(await album.added.isEmpty)
    }

    @Test func aCaptureInterruptedByLeavingTheAppIsSavedOnceOnReturn() async throws {
        let library = TestLibrary()
        library.settings.autoSave = true
        let album = Album()
        let saver = saver(library, album)
        let hold = Hold(saver)
        let photo = try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg")

        saver.add(photo.id)
        await hold.waitUntilDeveloped()
        saver.pause()
        hold.open()
        await saver.work?.value

        #expect(await album.added.isEmpty, "a render the background may have broken isn't used")
        #expect(library.reopenedSettings().capturesToSave == [photo.id], "kept across launches")

        saver.resume()
        await saver.work?.value

        #expect(await album.added.count == 1)
        #expect(library.reopenedSettings().capturesToSave.isEmpty)
    }

    /// Developing a full-size photo takes gigabytes; one that ends the app must not end every launch after it.
    @Test func aCaptureLeavesTheStoredLineBeforeItIsDeveloped() async throws {
        let library = TestLibrary()
        library.settings.autoSave = true
        let saver = saver(library, Album())
        let hold = Hold(saver)
        let photo = try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg")

        saver.add(photo.id)
        await hold.waitUntilDeveloped()

        #expect(library.reopenedSettings().capturesToSave.isEmpty)
        hold.open()
        await saver.work?.value
    }

    /// iOS can end the app while Photos is still adding the file.
    @Test func aCaptureStaysInTheStoredLineUntilPhotosHasIt() async throws {
        let library = TestLibrary()
        library.settings.autoSave = true
        let adding = AsyncStream.makeStream(of: Void.self)
        let finish = AsyncStream.makeStream(of: Void.self)
        let saver = saver(library) { _, _ in
            adding.continuation.yield()
            for await _ in finish.stream { break }
        }
        let photo = try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg")

        saver.add(photo.id)
        for await _ in adding.stream { break }
        #expect(library.reopenedSettings().capturesToSave == [photo.id])

        finish.continuation.finish()
        await saver.work?.value
        #expect(library.reopenedSettings().capturesToSave.isEmpty)
    }

    @Test func capturesWaitWhileAPhotoIsOpenInTheEditor() async throws {
        let library = TestLibrary()
        library.settings.autoSave = true
        let album = Album()
        let saver = saver(library, album)
        let photo = try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg")

        library.store.open(photo)
        saver.add(photo.id)
        // Longer than this small photo takes to develop and add.
        try await Task.sleep(for: .seconds(1))
        #expect(library.settings.capturesToSave == [photo.id])
        #expect(await album.added.isEmpty)

        library.store.close(photo)
        library.store.open(photo)
        try await Task.sleep(for: .seconds(1))
        #expect(await album.added.isEmpty, "opened again at once")

        library.store.close(photo)
        await saver.work?.value
        #expect(await album.added.count == 1)
    }

    @Test func openingAPhotoPutsTheCaptureBeingDevelopedBackInLine() async throws {
        let library = TestLibrary()
        library.settings.autoSave = true
        let album = Album()
        let saver = saver(library, album)
        let hold = Hold(saver)
        let photo = try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg")

        saver.add(photo.id)
        await hold.waitUntilDeveloped()
        library.store.open(photo)
        #expect(library.settings.capturesToSave == [photo.id])
        hold.open()
        library.store.close(photo)
        await saver.work?.value

        #expect(await album.added.count == 1)
        #expect(library.settings.capturesToSave.isEmpty)
    }

    @Test func aLibraryPreviewPutsTheCaptureBeingDevelopedBackInLineAndItIsSavedAfterwards() async throws {
        let library = TestLibrary()
        library.settings.autoSave = true
        let album = Album()
        let saver = saver(library, album)
        let hold = Hold(saver)
        let photo = try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg")

        saver.add(photo.id)
        await hold.waitUntilDeveloped()
        library.store.prepareForLargePreview()
        #expect(library.settings.capturesToSave == [photo.id])
        hold.open()
        await saver.work?.value

        #expect(await album.added.count == 1)
        #expect(library.settings.capturesToSave.isEmpty)
    }

    /// The library asks for the edited photo's new thumbnail then.
    @Test func closingTheEditorLeavesTimeBeforeTheNextExport() async throws {
        let library = TestLibrary()
        library.settings.autoSave = true
        let album = Album()
        let headStart = Duration.seconds(1)
        let saver = saver(library, headStart: headStart) {
            try await album.add($0, $1)
        }
        let photo = try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg")
        library.store.open(photo)
        saver.add(photo.id)
        try await Task.sleep(for: headStart * 2)

        let closed = ContinuousClock.now
        library.store.close(photo)
        await saver.work?.value

        #expect(ContinuousClock.now - closed >= headStart)
        #expect(await album.added.count == 1)
    }

    @Test func aDeletedCaptureIsSkipped() async throws {
        let library = TestLibrary()
        library.settings.autoSave = true
        let album = Album()
        let saver = saver(library, album)
        let photos = try await library.addPhotos(2)
        saver.pause()
        for photo in photos { saver.add(photo.id) }
        await library.store.delete(photos[0].id)

        saver.resume()
        await saver.work?.value

        #expect(await album.added.count == 1)
        #expect(saver.error == nil)
    }

    @Test func aCaptureDeletedWhileItDevelopsIsNotAdded() async throws {
        let library = TestLibrary()
        library.settings.autoSave = true
        let album = Album()
        let saver = saver(library, album)
        let hold = Hold(saver)
        let photo = try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg")

        saver.add(photo.id)
        await hold.waitUntilDeveloped()
        await library.store.delete(photo.id)
        hold.open()
        await saver.work?.value

        #expect(await album.added.isEmpty)
        #expect(saver.error == nil, "nothing failed")
    }

    @Test(arguments: [false, true])
    func turningAutoSaveOffStopsTheCapturesStillWaiting(leavingTheApp: Bool) async throws {
        let library = TestLibrary()
        library.settings.autoSave = true
        let album = Album()
        let saver = saver(library, album)
        let hold = Hold(saver)
        let photos = try await library.addPhotos(2)
        for photo in photos { saver.add(photo.id) }
        await hold.waitUntilDeveloped()

        library.settings.turnOffAutoSave()
        if leavingTheApp { saver.pause() }
        hold.open()
        await saver.work?.value
        saver.resume()
        await saver.work?.value

        #expect(await album.added.isEmpty)
        #expect(library.reopenedSettings().capturesToSave.isEmpty)
    }

    @Test func onlyADeniedStatusCanBeChangedInSettings() {
        #expect(PhotoLibrarySaver.Failure(.authorized) == nil)
        #expect(PhotoLibrarySaver.Failure(.limited) == nil)
        #expect(PhotoLibrarySaver.Failure(.denied)?.isPhotosAccessDenied == true)
        #expect(PhotoLibrarySaver.Failure(.restricted)?.isPhotosAccessDenied == false)
    }

    @Test(arguments: [(PhotoLibrarySaver.Failure.denied, CaptureAutoSaver.Failure.accessDenied), (.restricted, .accessRestricted)])
    func refusedAccessTurnsAutoSaveOffAndSaysWhy(refusal: PhotoLibrarySaver.Failure, reported: CaptureAutoSaver.Failure) async throws {
        let library = TestLibrary()
        library.settings.autoSave = true
        let saver = saver(library, Album(failure: refusal))
        for photo in try await library.addPhotos(2) { saver.add(photo.id) }

        await saver.work?.value

        #expect(!library.settings.autoSave)
        #expect(library.settings.capturesToSave.isEmpty)
        #expect(saver.error == reported)
    }

    @Test func aFailedSaveIsReportedAndTheNextOneStillRuns() async throws {
        let library = TestLibrary()
        library.settings.autoSave = true
        let album = Album()
        let saver = saver(library, album)
        let photos = try await library.addPhotos(2)
        try Data("not a photo".utf8).write(to: library.store.url(for: photos[0]))

        for photo in photos { saver.add(photo.id) }
        await saver.work?.value

        #expect(saver.error == .notSaved)
        #expect(await album.added.count == 1)
        #expect(library.settings.autoSave)
    }
}
