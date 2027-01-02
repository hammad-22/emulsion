import EmulsionCore
import Foundation
import Synchronization
import Testing

@testable import EmulsionKit

/// Taking the next photo while earlier ones are processed and saved (MOV-245).
@MainActor
struct CaptureBufferTests {
    @Test func shutterIsFreeWhileAPhotoIsSaved() async throws {
        let library = TestLibrary()
        let saves = SaveHold()
        library.holdSaves(with: saves)
        let model = library.camera()
        await model.start()

        let first = Task { await model.capture() }
        await saves.waitUntilSaving()

        #expect(model.acceptsShutter && model.acceptsInput)
        #expect(model.unsavedPhotoCount == 1)
        #expect(library.store.photos.isEmpty)
        let second = Task { await model.capture() }
        await CameraTestSupport.settle { model.unsavedPhotoCount == 2 }
        #expect(model.captureCount == 2)

        saves.releaseAll()
        await first.value
        await second.value
        #expect(library.store.photos.count == 2)
        #expect(model.unsavedPhotoCount == 0)
    }

    @Test func shutterIsFreeWhileAPhotoIsProcessedButTheCameraIsNotChanged() async {
        let library = TestLibrary()
        let shutter = ShutterHold()
        let model = library.camera(MockCameraSource(captureGate: shutter.gate, overlapsCaptures: true))
        await model.start()

        let first = Task { await model.capture() }
        await shutter.waitUntilCaptureStarts()
        await model.shutterIsFree()
        #expect(!model.acceptsInput)
        await model.select(.telephoto)
        #expect(model.capabilities?.lens == .wide)

        let second = Task { await model.pressHardwareShutter() }
        await shutter.waitUntilCaptureStarts()
        #expect(model.captureCount == 2)
        shutter.release()
        await first.value
        #expect(!model.acceptsInput, "the second photo is still in flight")
        shutter.release()
        await second.value

        #expect(model.acceptsInput)
        #expect(library.store.photos.count == 2)
    }

    /// The first press takes longest to process.
    @Test func photosKeepTheirOrderAndTheLookOfTheirOwnPress() async throws {
        let library = TestLibrary()
        let model = library.camera(MockCameraSource(overlapsCaptures: true, processingTimes: [.milliseconds(300), .milliseconds(1)]))
        await model.start()
        var presses: [Task<Void, Never>] = []
        for index in 1...2 {
            library.settings.recipe = try TestLooks.curated(index)
            presses.append(Task { await model.capture() })
            await CameraTestSupport.settle { model.captureCount == index }
            await model.shutterIsFree()
        }
        for press in presses { await press.value }

        let photos = Array(library.store.photos.reversed())
        try #require(photos.count == 2)
        for (photo, index) in zip(photos, 1...) {
            #expect(photo.adjustments == (try TestLooks.curated(index)).applying(to: .defaults(for: photo.id)))
        }
        #expect(model.lastCapture == photos.last)
        #expect(model.lastCaptures.last?.info.capturedAt == photos.last?.created, "dated when taken, not when saved")
    }

    @Test func aFullBufferHoldsTheShutterUntilThereIsRoom() async {
        let library = TestLibrary()
        let saves = SaveHold()
        library.holdSaves(with: saves)
        let model = library.camera(capacity: CaptureBuffer.expectedBytes(.standard, frames: 1))
        await model.start()
        let first = Task { await model.capture() }
        await saves.waitUntilSaving()
        #expect(!model.acceptsShutter)
        #expect(model.acceptsInput, "a full buffer doesn't hold the lenses")
        await model.capture()
        await model.pressHardwareShutter()
        #expect(model.captureCount == 1)

        saves.releaseAll()
        await first.value
        #expect(model.acceptsShutter)
        #expect(library.store.photos.count == 1)
    }

    @Test func bufferCountsBytes() {
        var buffer = CaptureBuffer(capacity: 300_000_000)
        #expect(buffer.hasRoom(for: 400_000_000), "an empty buffer takes any photo")
        for press in 1...4 {
            let bytes = CaptureBuffer.expectedBytes(.full, frames: 1)
            #expect(buffer.hasRoom(for: bytes))
            buffer.reserve(bytes, photos: 1, for: press)
        }
        #expect(!buffer.hasRoom(for: CaptureBuffer.expectedBytes(.standard, frames: 1)))
        #expect(buffer.photoCount == 4)
        buffer.fill(1, with: [])
        #expect(buffer.photoCount == 3)
        #expect(buffer.hasRoom(for: CaptureBuffer.expectedBytes(.full, frames: 1)))
    }

    @Test func twentyQuickPhotosStayWithinTheBuffer() async {
        let library = TestLibrary()
        let model = library.camera(
            MockCameraSource(overlapsCaptures: true), capacity: CaptureBuffer.expectedBytes(.standard, frames: 3))
        await model.start()
        var presses: [Task<Void, Never>] = []
        var mostBytes = 0
        while presses.count < 20 {
            if model.acceptsShutter {
                presses.append(Task { await model.capture() })
                await CameraTestSupport.settle { model.captureCount == presses.count }
            }
            mostBytes = max(mostBytes, model.buffer.usedBytes)
            await Task.yield()
        }
        for press in presses { await press.value }

        #expect(mostBytes > 0 && mostBytes <= model.buffer.capacity)
        #expect(library.store.photos.count == 20)
        #expect(model.unsavedPhotoCount == 0)
    }

    @Test func photosThatCannotBeSavedAreCountedAndTheRestStillSave() async {
        let library = TestLibrary()
        let saves = SaveHold(failures: 2)
        library.holdSaves(with: saves)
        let model = library.camera()
        await model.start()
        var presses: [Task<Void, Never>] = []
        for index in 1...3 {
            presses.append(Task { await model.capture() })
            await CameraTestSupport.settle { model.captureCount == index }
            await model.shutterIsFree()
        }
        saves.releaseAll()
        for press in presses { await press.value }

        #expect(model.error == .saveFailed(count: 2))
        #expect(library.store.photos.count == 1)
        #expect(model.unsavedPhotoCount == 0)
    }

    @Test func aFailedCaptureDoesNotHideAFailedSave() async {
        let library = TestLibrary()
        let model = library.camera(MockCameraSource(failingFormats: [.bayer]))
        await model.start()
        model.error = .saveFailed(count: 1)
        library.settings.captureFormat = .bayer

        await model.capture()

        #expect(model.error == .saveFailed(count: 1))
    }

    /// As opening the library or leaving the app right after the shutter.
    @Test func stoppingWaitsForThePhotoInFlight() async {
        let library = TestLibrary()
        let shutter = ShutterHold()
        let source = MockCameraSource(captureGate: shutter.gate)
        let model = library.camera(source)
        await model.start()

        let capture = Task { await model.capture() }
        await shutter.waitUntilCaptureStarts()
        let stop = Task { await model.stop() }
        await CameraTestSupport.settle { model.status == .idle }
        for _ in 0..<100 { await Task.yield() }
        shutter.release()
        await capture.value
        await stop.value

        #expect(model.error == nil)
        #expect(library.store.photos.count == 1)
        #expect(await source.readExposure() == nil, "the source is stopped once the photo is in")
    }

    /// SwiftUI cancels the task that stops the camera when the person comes straight back.
    @Test func cancelingTheStopStillWaitsForThePhoto() async {
        let library = TestLibrary()
        let shutter = ShutterHold()
        let model = library.camera(MockCameraSource(captureGate: shutter.gate))
        await model.start()
        let capture = Task { await model.capture() }
        await shutter.waitUntilCaptureStarts()
        let stop = Task { await model.stop() }
        await CameraTestSupport.settle { model.status == .idle }

        stop.cancel()
        for _ in 0..<100 { await Task.yield() }
        shutter.release()
        await capture.value
        await stop.value

        #expect(model.error == nil)
        #expect(library.store.photos.count == 1)
    }

    @Test func aStartDuringThatWaitKeepsTheCameraRunning() async {
        let library = TestLibrary()
        let shutter = ShutterHold()
        let source = MockCameraSource(captureGate: shutter.gate)
        let model = library.camera(source)
        await model.start()

        let capture = Task { await model.capture() }
        await shutter.waitUntilCaptureStarts()
        let stop = Task { await model.stop() }
        await CameraTestSupport.settle { model.status == .idle }
        await model.start()
        shutter.release()
        await capture.value
        await stop.value

        #expect(model.status == .running)
        #expect(await source.readExposure() != nil)
        #expect(library.store.photos.count == 1)
    }

    /// The camera never finishes the first photo until the end.
    @Test func aPhotoThatNeverArrivesHoldsNothingUpAndIsKeptIfItComesLate() async {
        let library = TestLibrary()
        let shutter = ShutterHold()
        let source = MockCameraSource(captureGate: shutter.gate)
        let model = library.camera(source)
        model.photoTimeout = .milliseconds(20)
        await model.start()

        await model.capture()

        #expect(model.error == .captureFailed)
        #expect(model.acceptsShutter && model.acceptsInput)
        #expect(model.unsavedPhotoCount == 0)
        shutter.release()
        while library.store.photos.isEmpty { await Task.yield() }
        #expect(library.store.photos.count == 1)
    }

    @Test func aPairsSecondPhotoIsNotTakenAfterGivingUpOnTheFirst() async {
        let library = TestLibrary()
        library.settings.captureFormat = .both
        let shutter = ShutterHold()
        let source = MockCameraSource(captureGate: shutter.gate)
        let model = library.camera(source)
        model.photoTimeout = .milliseconds(20)
        await model.start()

        await model.capture()
        model.error = nil
        shutter.release()
        shutter.release()
        while library.store.photos.isEmpty || model.unsavedPhotoCount > 0 { await Task.yield() }

        #expect(await source.capturedFormats.count == 1)
        #expect(library.store.photos.count == 1)
        #expect(model.error == nil, "reported once")
    }

    @Test func aStuckPhotoDoesNotHoldBackTheOnesAfterIt() async {
        let library = TestLibrary()
        let model = library.camera(MockCameraSource(overlapsCaptures: true, processingTimes: [.seconds(600), .zero]))
        await model.start()
        let patient = model.photoTimeout
        model.photoTimeout = .milliseconds(200)
        let stuck = Task { await model.capture() }
        await CameraTestSupport.settle { model.captureCount == 1 }
        await model.shutterIsFree()
        // For the next press only: a busy Mac can take longer than the short one.
        model.photoTimeout = patient

        await model.capture()
        await stuck.value

        #expect(library.store.photos.count == 1)
        #expect(model.unsavedPhotoCount == 0)
        await model.stop()
        #expect(model.status == .idle)
    }

    @Test func hardwarePressWithADialedStopWaitsForThePhotoInFlight() async {
        let library = TestLibrary()
        let shutter = ShutterHold()
        let model = library.camera(MockCameraSource(captureGate: shutter.gate, overlapsCaptures: true))
        await model.start()
        let first = Task { await model.capture() }
        await shutter.waitUntilCaptureStarts()
        await model.shutterIsFree()
        model.dialedExposure = .shutter(seconds: 1.0 / 500)

        await model.pressHardwareShutter()
        #expect(model.captureCount == 1)
        #expect(model.dialedExposure != nil)

        shutter.release()
        await first.value
        await shutter.waitUntilCaptureStarts()
        #expect(model.captureCount == 2)
        #expect(model.capabilities?.exposure?.shutterSeconds == 1.0 / 500)
        shutter.release()
        while model.unsavedPhotoCount > 0 { await Task.yield() }
    }
}

extension CameraModel {
    fileprivate func shutterIsFree() async {
        while !acceptsShutter { await Task.yield() }
    }
}

/// Holds each save once its file is written, until released; the first `failures` then fail.
private final class SaveHold: Sendable {
    let importer: OriginalImporter
    private let started: AsyncStream<Void>
    private let releases: AsyncStream<Void>.Continuation

    init(failures: Int = 0) {
        let (started, startedContinuation) = AsyncStream.makeStream(of: Void.self)
        let (release, releaseContinuation) = AsyncStream.makeStream(of: Void.self)
        let failuresLeft = Mutex(failures)
        importer = OriginalImporter { _ in
            startedContinuation.yield()
            for await _ in release {}
            let fails = failuresLeft.withLock { left in
                defer { left = max(left - 1, 0) }
                return left > 0
            }
            if fails { throw EmulsionError.librarySaveFailed }
        }
        self.started = started
        releases = releaseContinuation
    }

    func waitUntilSaving() async {
        for await _ in started { break }
    }

    func releaseAll() { releases.finish() }
}

extension TestLibrary {
    fileprivate func holdSaves(with hold: SaveHold) {
        store = PhotoStore(folder: folder, renderService: renderService, importer: hold.importer)
    }

    fileprivate func camera(_ source: MockCameraSource = MockCameraSource(), capacity: Int) -> CameraModel {
        CameraModel(
            source: source, store: store, settings: settings, viewfinderRenderer: renderService, buffer: CaptureBuffer(capacity: capacity)
        ).waitingForPhotos()
    }
}
