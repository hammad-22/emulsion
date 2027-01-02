import CoreGraphics
import EmulsionCore
import Foundation
import Testing

@testable import EmulsionKit

@MainActor
struct CameraModelCaptureTests {
    @Test func switchingLensUpdatesCapabilities() async {
        let library = TestLibrary()
        let model = library.camera(MockCameraSource())
        await model.start()

        await model.select(.ultraWide)

        #expect(model.capabilities?.lens == .ultraWide)
        #expect(model.capabilities?.supportsFullResolution == false)
    }

    @Test func selectingAnInSensorStopUpdatesTheSameLensAndSurvivesRestart() async {
        let library = TestLibrary()
        let source = MockCameraSource(lenses: [
            LensOption(lens: .wide, magnification: 1),
            LensOption(lens: .wide, magnification: 2, zoomFactor: 2),
        ])
        let model = library.camera(source)
        await model.start()
        await model.select(.wide, zoomFactor: 2)
        #expect(model.capabilities?.zoomFactor == 2)
        #expect(model.capabilities?.supportsFullResolution == false)

        await model.stop()
        await model.start()
        #expect(model.capabilities?.zoomFactor == 2)

        await model.select(.wide)
        #expect(model.capabilities?.zoomFactor == 1)
        #expect(model.capabilities?.supportsFullResolution == true)
    }

    @Test func focusForwardsThePointAndShowsTheReticle() async {
        let library = TestLibrary()
        let source = MockCameraSource()
        let model = library.camera(source)
        model.focusIndicatorDuration = .seconds(600)
        await model.start()
        let point = CGPoint(x: 0.25, y: 0.75)

        await model.focus(at: point)

        #expect(model.focusPoint == point)
        #expect(await source.lastFocusPoint == point)
    }

    @Test(.timeLimit(.minutes(10))) func theFocusReticleGoesAway() async throws {
        let library = TestLibrary()
        let model = library.camera()
        model.focusIndicatorDuration = .milliseconds(20)
        await model.start()
        await model.focus(at: CGPoint(x: 0.25, y: 0.75))
        while model.focusPoint != nil { try await Task.sleep(for: .milliseconds(20)) }
    }

    @Test func hardwareShutterIsHeldThroughACaptureAndIgnoresExtraPresses() async {
        let library = TestLibrary()
        let hold = ShutterHold()
        let model = library.camera(MockCameraSource(captureGate: hold.gate))
        #expect(!model.handlesHardwareShutter, "a stopped camera leaves the volume buttons to the system")
        await model.start()
        #expect(model.handlesHardwareShutter)

        let capture = Task { await model.capture() }
        await hold.waitUntilCaptureStarts()
        #expect(!model.acceptsInput)
        #expect(model.handlesHardwareShutter)
        await model.pressHardwareShutter()
        #expect(model.captureCount == 1)

        hold.release()
        await capture.value
        await model.stop()
        #expect(!model.handlesHardwareShutter)
    }

    @Test func hardwareShutterIsReleasedWhilePausedOrShowingAnError() async {
        let library = TestLibrary()
        let model = library.camera()
        await model.start()

        model.handle(.interrupted(.inUseByAnotherApp))
        #expect(!model.handlesHardwareShutter)
        model.handle(.interruptionEnded)
        #expect(model.handlesHardwareShutter)

        model.error = .captureFailed
        #expect(!model.handlesHardwareShutter)
        model.error = nil
        #expect(model.handlesHardwareShutter)
    }

    @Test func hardwarePressDuringAnExposureChangeIsTakenAfterIt() async {
        let library = TestLibrary()
        let hold = ShutterHold()
        let model = library.camera(MockCameraSource(exposureGate: hold.gate))
        await model.start()

        let change = Task { await model.changeExposure(.iso(400)) }
        await hold.waitUntilCaptureStarts()
        await model.pressHardwareShutter()
        #expect(model.captureCount == 0)
        hold.release()
        await change.value
        await CameraTestSupport.settle { model.captureCount == 1 }

        #expect(model.captureCount == 1)
        #expect(model.capabilities?.exposure?.iso == 400)
    }

    @Test func hardwarePressWhileDraggingARulerUsesTheStopShown() async {
        let library = TestLibrary()
        let model = library.camera()
        await model.start()
        model.dialedExposure = .shutter(seconds: 1.0 / 500)

        await model.pressHardwareShutter()

        #expect(model.capabilities?.exposure?.shutterSeconds == 1.0 / 500)
        #expect(model.captureCount == 1)
        #expect(model.dialedExposure == nil)
    }

    @Test func captureAddsOneUneditedPhotoToTheLibrary() async throws {
        let library = TestLibrary()
        let existing = try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg")
        let model = library.camera(MockCameraSource())
        await model.start()

        library.settings.resolution = .full
        await model.capture()

        let captured = try #require(model.lastCapture)
        #expect(library.store.photos.map(\.id) == [captured.id, existing.id], "newest first")
        #expect(FileManager.default.fileExists(atPath: library.store.url(for: captured).path(percentEncoded: false)))
        #expect(captured.adjustments == .defaults(for: captured.id))
        #expect(model.captureCount == 1)
        #expect(!model.isCapturing)
        #expect(model.error == nil)
    }

    @Test func flashCyclesAndReachesTheStillCapture() async {
        let library = TestLibrary()
        let source = MockCameraSource()
        let model = library.camera(source)
        await model.start()
        library.settings.resolution = .full

        #expect(model.flashMode == .off)
        model.cycleFlashMode()
        #expect(model.flashMode == .on)
        await model.capture()
        #expect(await source.capturedFlashModes.last == .on)
        #expect(await source.lastCaptureResolution == .standard)
        model.cycleFlashMode()
        #expect(model.flashMode == .auto)
        await model.capture()
        #expect(await source.capturedFlashModes.last == .auto)
        #expect(await source.lastCaptureResolution == .full)
        #expect(library.settings.resolution == .full)
        model.cycleFlashMode()
        #expect(model.flashMode == .off)
    }

    @Test func flashStaysOffWhenItIsUnsupported() async {
        let library = TestLibrary()
        let source = MockCameraSource(flashModes: [.off])
        let model = library.camera(source)
        await model.start()

        model.cycleFlashMode()
        #expect(model.flashMode == .off)
        await model.capture()
        #expect(await source.capturedFlashModes.last == .off)
    }

    @Test func captureStartsWithTheRecipeAsItsEdit() async throws {
        let library = TestLibrary()
        let recipe = try TestLooks.curated(1)
        library.settings.recipe = recipe
        let model = library.camera()
        await model.start()

        await model.capture()

        let captured = try #require(model.lastCapture)
        // As applying the look in the editor would: the recipe, with the photo's own grain seed.
        let expected = recipe.applying(to: .defaults(for: captured.id))
        #expect(captured.adjustments == expected)
        #expect(library.reopened().photo(captured.id)?.adjustments == expected, "saved in the index")
    }

    @Test func captureKeepsTheRecipeAtShutterPress() async throws {
        let library = TestLibrary()
        let shutter = ShutterHold()
        library.settings.recipe = try TestLooks.curated(1)
        let model = library.camera(MockCameraSource(captureGate: shutter.gate))
        await model.start()

        let capture = Task { await model.capture() }
        await shutter.waitUntilCaptureStarts()
        model.recipe = try TestLooks.curated(2)
        shutter.release()
        await capture.value

        let captured = try #require(model.lastCapture)
        let first = try TestLooks.curated(1)
        #expect(captured.adjustments == first.applying(to: .defaults(for: captured.id)))
    }

    @Test func lensSwitchIsIgnoredWhileCapturing() async throws {
        let library = TestLibrary()
        let shutter = ShutterHold()
        let model = library.camera(MockCameraSource(captureGate: shutter.gate))
        await model.start()

        let capture = Task { await model.capture() }
        await shutter.waitUntilCaptureStarts()
        await model.select(.telephoto)
        #expect(model.capabilities?.lens == .wide)
        shutter.release()
        await capture.value

        #expect(model.lastCapture != nil)
        #expect(model.error == nil)
    }

    @Test func failedCaptureReportsAndAddsNothing() async {
        let library = TestLibrary()
        let model = library.camera(MockCameraSource(captureError: .captureFailed))
        await model.start()

        await model.capture()

        #expect(model.error == .captureFailed)
        #expect(library.store.photos.isEmpty)
        #expect(model.lastCapture == nil)
    }

    @Test func fullResolutionFallsBackWhereTheLensLacksIt() async {
        let library = TestLibrary()
        let source = MockCameraSource()
        let model = library.camera(source)
        await model.start()
        await model.select(.ultraWide)

        library.settings.resolution = .full
        await model.capture()

        #expect(await source.lastCaptureResolution == .standard)
        await model.select(.wide)
        library.settings.resolution = .full
        await model.capture()
        #expect(await source.lastCaptureResolution == .full)
    }

    @Test func nothingIsCapturedWhileStopped() async {
        let library = TestLibrary()
        let model = library.camera(MockCameraSource())

        await model.capture()

        #expect(library.store.photos.isEmpty)
        #expect(model.captureCount == 0)
    }
}
