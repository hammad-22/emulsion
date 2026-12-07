import Foundation
import Testing

@testable import EmulsionKit

@MainActor
struct CameraModelCaptureFormatTests {
    @Test func automaticTakesOneProRAWPhotoAsBefore() async throws {
        let library = TestLibrary()
        let source = MockCameraSource()
        let model = library.camera(source)
        await model.start()

        await model.capture()

        #expect(library.settings.captureFormat == .automatic)
        #expect(await source.capturedFormats == [.proRAW])
        #expect(library.store.photos.count == 1)
        let result = try #require(model.lastCaptures.only)
        #expect(result.info.format == .proRAW)
        #expect(result.info.pair == nil)
        #expect(model.lastCapture == result.photo)
        #expect(model.captureCount == 1)
    }

    @Test func automaticTakesBayerWhereTheLensLacksProRAW() async {
        let library = TestLibrary()
        let source = MockCameraSource(rawFormats: [.bayer])
        let model = library.camera(source)
        await model.start()

        await model.capture()

        #expect(await source.capturedFormats == [.bayer])
        #expect(model.lastCaptures.map(\.info.format) == [.bayer])
    }

    @Test func aZoomedStopOffersProRAWOnlySoBothFallsBackToOneFrame() async throws {
        let library = TestLibrary()
        let source = MockCameraSource(lenses: [
            LensOption(lens: .wide, magnification: 1), LensOption(lens: .wide, magnification: 2, zoomFactor: 2),
        ])
        let model = library.camera(source)
        library.settings.captureFormat = .both
        library.settings.resolution = .full
        await model.start()
        await model.select(.wide, zoomFactor: 2)

        #expect(model.capabilities?.availableRAWFormats == [.proRAW])
        #expect(
            model.capabilities?.unavailableReason(for: .both, flashMode: .off) == "Both needs Bayer RAW, which is available at 1× only.")
        await model.capture()

        #expect(await source.capturedFormats == [.proRAW])
        let result = try #require(model.lastCaptures.only)
        #expect(result.info.pair == nil)
        #expect(result.info.requestedResolution == .standard)
        #expect(model.error == nil)
    }

    @Test func automaticOnAZoomedStopCapturesOneProRAWFrame() async throws {
        let library = TestLibrary()
        let source = MockCameraSource(lenses: [
            LensOption(lens: .wide, magnification: 1), LensOption(lens: .wide, magnification: 2, zoomFactor: 2),
        ])
        let model = library.camera(source)
        library.settings.captureFormat = .automatic
        await model.start()
        await model.select(.wide, zoomFactor: 2)

        #expect(model.capabilities?.unavailableReason(for: .automatic, flashMode: .off) == nil)
        await model.capture()

        #expect(await source.capturedFormats == [.proRAW])
        #expect(try #require(model.lastCaptures.only).info.pair == nil)
        #expect(model.error == nil)
    }

    @Test func bothTakesRAWThenProRAWAsOnePair() async throws {
        let library = TestLibrary()
        let source = MockCameraSource()
        let model = library.camera(source)
        library.settings.captureFormat = .both
        await model.start()

        await model.capture()

        #expect(await source.capturedFormats == [.bayer, .proRAW])
        #expect(model.lastCaptures.map(\.info.format) == [.bayer, .proRAW])
        #expect(model.lastCaptures.map(\.info.flashFired) == [false, false], "the flash is off")
        #expect(library.store.photos.map(\.id) == model.lastCaptures.reversed().map(\.photo.id), "newest first")
        let pairs = model.lastCaptures.compactMap(\.info.pair)
        #expect(pairs.count == 2)
        #expect(Set(pairs.map(\.id)).count == 1, "one pair")
        #expect(pairs.map(\.index) == [0, 1])
        #expect(pairs.allSatisfy { $0.count == 2 })
        #expect(pairs[0].gapSeconds == nil)
        #expect(try #require(pairs[1].gapSeconds) >= 0)
        #expect(model.lastCapture == model.lastCaptures.last?.photo)
        #expect(model.captureCount == 1, "one shutter press")
        #expect(!model.isCapturing)
        #expect(model.error == nil)
    }

    @Test func bothIsUnavailableWithTheFlashOnAndTakesOneFlashFrame() async throws {
        let library = TestLibrary()
        let source = MockCameraSource()
        let model = library.camera(source)
        library.settings.captureFormat = .both
        library.settings.resolution = .full
        await model.start()
        model.cycleFlashMode()

        #expect(model.flashMode == .on)
        #expect(model.capabilities?.unavailableReason(for: .both, flashMode: .on) == "Both is unavailable with the flash on.")
        #expect(model.capabilities?.unavailableReason(for: .both, flashMode: .auto) == nil)
        await model.capture()

        #expect(await source.capturedFormats == [.proRAW])
        #expect(await source.capturedFlashModes == [.on])
        let result = try #require(model.lastCaptures.only)
        #expect(result.info.pair == nil)
        #expect(result.info.flashMode == .on)
        #expect(result.info.flashFired == true)
        #expect(result.info.requestedResolution == .standard, "flash on captures 12 MP")
        #expect(model.error == nil)
    }

    @Test func bothWithAutoFlashTakesTheSecondFrameWithoutFlash() async throws {
        let library = TestLibrary()
        let source = MockCameraSource()
        let model = library.camera(source)
        library.settings.captureFormat = .both
        library.settings.resolution = .full
        await model.start()
        model.cycleFlashMode()
        model.cycleFlashMode()

        #expect(model.flashMode == .auto)
        await model.capture()

        #expect(await source.capturedFormats == [.bayer, .proRAW])
        #expect(await source.capturedFlashModes == [.auto, .off])
        #expect(model.lastCaptures.map(\.info.flashMode) == [.auto, .off])
        #expect(model.lastCaptures.compactMap(\.info.pair).count == 2)
        #expect(model.lastCaptures.map(\.info.requestedResolution) == [.full, .full])
    }

    @Test(arguments: CameraFlashMode.allCases)
    func automaticTakesOneFrameWithTheFlashMode(_ flash: CameraFlashMode) async throws {
        let library = TestLibrary()
        let source = MockCameraSource()
        let model = library.camera(source)
        library.settings.resolution = .full
        await model.start()
        while model.flashMode != flash { model.cycleFlashMode() }

        await model.capture()

        #expect(await source.capturedFlashModes == [flash])
        #expect(await source.lastCaptureResolution == (flash == .on ? .standard : .full))
        let result = try #require(model.lastCaptures.only)
        #expect(result.info.flashMode == flash)
        #expect(result.info.pair == nil)
    }

    @Test func staysCapturingAcrossThePairAndStoresItOnceBothAreTaken() async {
        let library = TestLibrary()
        let shutter = ShutterHold()
        let model = library.camera(MockCameraSource(captureGate: shutter.gate))
        library.settings.captureFormat = .both
        await model.start()

        let capture = Task { await model.capture() }
        await shutter.waitUntilCaptureStarts()
        shutter.release()
        await shutter.waitUntilCaptureStarts()
        #expect(model.isCapturing)
        #expect(model.lastCaptures.isEmpty && library.store.photos.isEmpty, "storing the first frame never delays the second")
        shutter.release()
        await capture.value

        #expect(!model.isCapturing)
        #expect(model.lastCaptures.count == 2)
    }

    @Test func aFailedSecondFrameKeepsTheFirst() async throws {
        let library = TestLibrary()
        let model = library.camera(MockCameraSource(failingFormats: [.proRAW]))
        library.settings.captureFormat = .both
        await model.start()

        await model.capture()

        #expect(model.error == .captureFailed)
        let first = try #require(model.lastCaptures.only)
        #expect(first.info.format == .bayer)
        #expect(first.info.pair?.index == 0)
        #expect(library.store.photos.map(\.id) == [first.photo.id])
        #expect(!model.isCapturing)
    }

    @Test func bothFallsBackToOneFrameWhereTheLensOffersOneFormat() async throws {
        let library = TestLibrary()
        let source = MockCameraSource(rawFormats: [.proRAW])
        let model = library.camera(source)
        library.settings.captureFormat = .both
        await model.start()

        await model.capture()

        #expect(await source.capturedFormats == [.proRAW])
        #expect(try #require(model.lastCaptures.only).info.pair == nil)
    }

    @Test func aPressThatStoresNothingKeepsTheLastCaptures() async throws {
        let library = TestLibrary()
        let model = library.camera(MockCameraSource(failingFormats: [.bayer]))
        await model.start()
        await model.capture()
        let earlier = try #require(model.lastCapture)

        library.settings.captureFormat = .bayer
        await model.capture()

        #expect(model.error == .captureFailed)
        #expect(model.lastCapture == earlier)
    }

    @Test func recorderHearsOfEveryStoredPhoto() async throws {
        let library = TestLibrary()
        let model = library.camera()
        library.settings.captureFormat = .both
        var recorded: [(id: PhotoRecord.ID, info: CaptureInfo)] = []
        model.captureRecorder = { recorded.append(($0, $1)) }
        await model.start()

        await model.capture()

        #expect(recorded.map(\.id) == model.lastCaptures.map(\.photo.id))
        #expect(recorded.map(\.info) == model.lastCaptures.map(\.info))
    }

    @Test func infoDescribesTheShot() async throws {
        let library = TestLibrary()
        let model = library.camera()
        library.settings.resolution = .full
        library.settings.captureFormat = .bayer
        await model.start()

        await model.capture()

        let info = try #require(model.lastCaptures.only).info
        #expect(info.format == .bayer)
        #expect(info.requestedResolution == .full)
        #expect(info.lens == .wide)
        #expect(info.deviceModel == DeviceModel.identifier)
        #expect(info.rawPixelWidth != nil && info.exposureSeconds != nil)
    }

    @Test func storedRecordsKeepTheirFormat() async throws {
        let library = TestLibrary()
        let model = library.camera()
        library.settings.captureFormat = .both
        await model.start()

        await model.capture()

        for record in library.store.photos {
            let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(record)) as? [String: Any]
            #expect(Set(try #require(encoded).keys) == ["id", "created", "fileName", "isRAW", "adjustments"])
        }
    }
}

extension Array {
    /// The one element, or nil if there are none or several.
    fileprivate var only: Element? { count == 1 ? first : nil }
}
