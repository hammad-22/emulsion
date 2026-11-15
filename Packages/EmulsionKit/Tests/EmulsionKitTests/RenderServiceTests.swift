import EmulsionCore
import EmulsionFixtures
import Foundation
import ImageIO
import Testing

@testable import EmulsionKit

@MainActor
struct RenderServiceTests {
    @Test func resizesWithinOneStepReuseTheCachedDevelop() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg"))
        let service = library.renderService
        let name = url.absoluteString

        _ = try await service.image(url, .init(), maxDimension: 900)
        _ = try await service.image(url, .init(), maxDimension: 1024)
        let afterSmallResize = await service.cachedPreviewKeys
        #expect(afterSmallResize == ["\(name)@1024"])

        _ = try await service.image(url, .init(), maxDimension: 1025)
        let afterLargeResize = await service.cachedPreviewKeys
        #expect(afterLargeResize == ["\(name)@1024", "\(name)@1280"])
    }

    @Test func originalIsUndevelopedAndFitsTheSize() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg"))

        let original = try await library.renderService.original(url, maxDimension: 100)

        #expect(max(original.width, original.height) == 100)
        let cached = await library.renderService.cachedPreviewKeys
        #expect(cached.isEmpty, "showing the original doesn't develop the photo")
    }
}

extension RenderServiceTests {
    @Test func thumbnailsAreKeptPerEditAndForgottenWithThePhoto() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg"))
        let service = library.renderService
        var warmer = Adjustments()
        warmer.warmth = 0.5

        #expect(service.cachedThumbnail(url, .init(), maxDimension: 300) == nil)
        let rendered = try await service.image(url, .init(), maxDimension: 300)
        #expect(service.cachedThumbnail(url, .init(), maxDimension: 300) === rendered)
        #expect(service.cachedThumbnail(url, warmer, maxDimension: 300) == nil, "a different edit is a different thumbnail")

        await service.forget(url)
        #expect(service.cachedThumbnail(url, .init(), maxDimension: 300) == nil)
    }

    /// The process is part of the edit, so a digicam thumbnail never stands in for the film one (MOV-149).
    @Test func thumbnailsAreKeptPerProcess() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg"))
        let service = library.renderService
        var digicam = Adjustments()
        digicam.process = .digicam

        let film = try await service.image(url, .init(), maxDimension: 300)
        #expect(service.cachedThumbnail(url, digicam, maxDimension: 300) == nil)
        let rendered = try await service.image(url, digicam, maxDimension: 300)
        #expect(rendered !== film)
        #expect(service.cachedThumbnail(url, digicam, maxDimension: 300) === rendered)
        #expect(service.cachedThumbnail(url, .init(), maxDimension: 300) === film)
    }

    @Test func latestEditorRenderIsKeptUntilThePhotoIsForgotten() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg"))
        let service = library.renderService

        _ = try await service.original(url, maxDimension: 900)
        #expect(service.latestRender(url) == nil, "an original is never a stand-in for the edit")
        let rendered = try await service.image(url, .init(), maxDimension: 900)
        #expect(service.latestRender(url) === rendered)
        _ = try await service.image(url, .init(), maxDimension: 300)
        #expect(service.latestRender(url) === rendered, "thumbnails don't replace it")

        await service.forget(url)
        #expect(service.latestRender(url) == nil)
    }

    @Test func sameNamedPhotosInDifferentFoldersHaveSeparateCaches() async throws {
        let library = TestLibrary()
        _ = library.store
        let firstFolder = library.folder.appending(path: "first")
        let secondFolder = library.folder.appending(path: "second")
        try FileManager.default.createDirectory(at: firstFolder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: secondFolder, withIntermediateDirectories: true)
        let first = firstFolder.appending(path: "photo.jpg")
        let second = secondFolder.appending(path: "photo.jpg")
        try Data(contentsOf: PhotoStore.sampleURLs[0]).write(to: first)
        try Data(contentsOf: PhotoStore.sampleURLs[1]).write(to: second)
        let service = library.renderService

        _ = try await service.image(first, .init(), maxDimension: 300)
        #expect(service.cachedThumbnail(second, .init(), maxDimension: 300) == nil)
        _ = try await service.image(second, .init(), maxDimension: 300)
        let keys = await service.cachedPreviewKeys
        #expect(keys.count == 2, "the developed sources are independent, too")

        await service.forget(first)
        let remaining = await service.cachedPreviewKeys
        #expect(remaining == ["\(second.absoluteString)@512"])
    }

    @Test func editorSizedRendersAreNotKept() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg"))

        _ = try await library.renderService.image(url, .init(), maxDimension: 1200)

        #expect(library.renderService.cachedThumbnail(url, .init(), maxDimension: 1200) == nil)
    }
}

extension RenderServiceTests {
    /// The anchor is measured on the file's first develop and reused for other sizes and the
    /// export, which then match a service that measures it for them.
    @Test func exposureAnchorIsMeasuredOncePerFileAndReused() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestPhoto.anchoredRAW, fileExtension: "dng"))
        let service = library.renderService
        let fresh = { TestLibrary().renderService }

        #expect(service.exposureAnchor(url) == nil)
        _ = try await service.image(url, .init(), maxDimension: 256)
        let anchor = try #require(service.exposureAnchor(url))
        #expect(anchor != 0)

        let reused = try await service.image(url, .init(), maxDimension: 512)
        let measured = try await fresh().image(url, .init(), maxDimension: 512)
        #expect(TestPixels.rgba(reused) == TestPixels.rgba(measured))
        let exported = try await service.export(url, .init(), format: .jpeg)
        let exportedFresh = try await fresh().export(url, .init(), format: .jpeg)
        #expect(TestPixels.rgba(try Self.decoded(exported)) == TestPixels.rgba(try Self.decoded(exportedFresh)))
        #expect(service.exposureAnchor(url) == anchor)

        await service.forget(url)
        #expect(service.exposureAnchor(url) == nil)
    }

    private static func decoded(_ data: Data) throws -> CGImage {
        try #require(CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
    }
}

// MARK: RAW white balance (MOV-10)

extension RenderServiceTests {
    static var tungstenWhiteBalance: Adjustments { whiteBalance(SyntheticDNG.illuminantAKelvin) }

    static func whiteBalance(_ kelvin: Double, tint: Double = 0) -> Adjustments {
        var adjustments = Adjustments.neutral
        adjustments.whiteBalance = CameraWhiteBalance(temperature: kelvin, tint: tint)
        return adjustments
    }

    @Test func newWhiteBalanceRedevelopsAndReplacesTheCachedDevelop() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestRAW.tungstenTaggedAsDaylight, fileExtension: "dng"))
        let service = library.renderService
        let key = "\(url.absoluteString)@1024"

        let asShot = try await service.image(url, .neutral, maxDimension: 900)
        let corrected = try await service.image(url, Self.tungstenWhiteBalance, maxDimension: 900)
        #expect(await service.developCount == 2)
        #expect(await service.cachedPreviewKeys == [key], "one develop per photo and size, whatever the white balance")
        #expect(try TestRAW.grayCast(corrected) < TestRAW.grayCast(asShot), "the develop used the new white balance")

        var cooler = Self.tungstenWhiteBalance
        for kelvin in [3000.0, 3200, 3400] {
            cooler.whiteBalance?.temperature = kelvin
            _ = try await service.image(url, cooler, maxDimension: 900)
        }
        #expect(await service.cachedPreviewKeys == [key], "a temperature drag doesn't fill the cache")
        #expect(await service.developCount == 5)
    }

    /// Only a RAW photo develops again for a new white balance; the developer ignores it on others.
    @Test func whiteBalanceRedevelopsOnlyRAWPhotos() async throws {
        let library = TestLibrary()
        let jpeg = library.store.url(for: try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg"))
        let raw = library.store.url(for: try await library.store.add(TestRAW.tungstenTaggedAsDaylight, fileExtension: "dng"))
        let service = library.renderService

        _ = try await service.image(jpeg, .neutral, maxDimension: 900)
        _ = try await service.image(jpeg, Self.tungstenWhiteBalance, maxDimension: 900)
        #expect(await service.developCount == 1, "a JPEG isn't developed again for a white balance")

        _ = try await service.image(raw, .neutral, maxDimension: 900)
        _ = try await service.image(raw, Self.tungstenWhiteBalance, maxDimension: 900)
        #expect(await service.developCount == 3, "a RAW photo is")
    }

    @Test func sameWhiteBalanceReusesTheCachedDevelop() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestRAW.tungstenTaggedAsDaylight, fileExtension: "dng"))
        let service = library.renderService
        var warmer = Self.tungstenWhiteBalance
        warmer.warmth = 0.4

        _ = try await service.image(url, Self.tungstenWhiteBalance, maxDimension: 900)
        _ = try await service.image(url, warmer, maxDimension: 900)
        #expect(await service.developCount == 1, "printer lights only re-run the look")
    }

    /// The anchor is measured as shot, so a new white balance develops again with the file's anchor.
    @Test func newWhiteBalanceReusesTheExposureAnchor() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestPhoto.anchoredRAW, fileExtension: "dng"))
        let service = library.renderService

        _ = try await service.image(url, .neutral, maxDimension: 512)
        let anchor = try #require(service.exposureAnchor(url))
        #expect(anchor != 0)
        let reused = try await service.image(url, Self.tungstenWhiteBalance, maxDimension: 512)
        #expect(await service.developCount == 2, "the white balance developed again")
        #expect(service.exposureAnchor(url) == anchor)
        let measured = try await TestLibrary().renderService.image(url, Self.tungstenWhiteBalance, maxDimension: 512)
        #expect(TestPixels.rgba(reused) == TestPixels.rgba(measured))
    }

    @Test func exportDevelopsAtTheWhiteBalance() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestRAW.tungstenTaggedAsDaylight, fileExtension: "dng"))
        let service = library.renderService

        func decoded(_ adjustments: Adjustments) async throws -> CGImage {
            let data = try await service.export(url, adjustments, format: .jpeg)
            let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
            return try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        }
        let asShot = try TestRAW.grayCast(await decoded(.neutral))
        let corrected = try TestRAW.grayCast(await decoded(Self.tungstenWhiteBalance))
        #expect(corrected < asShot, "gray cast \(corrected) codes at 2856 K, \(asShot) as shot")
        // Measured 0 codes at 2856 K, 98 as shot.
        #expect(corrected <= 1, "gray cast \(corrected) codes at 2856 K")
    }

    /// A tungsten stock develops RAW at its 3200 K balance when no white balance is set (MOV-148): the gray patch lit by
    /// illuminant A (2856 K) prints near neutral in the preview and the export alike, where the daylight stock prints
    /// it as shot; a white balance the user sets still wins.
    @Test func tungstenStockDevelopsAtItsFilmBalance() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestRAW.tungstenTaggedAsDaylight, fileExtension: "dng"))
        let service = library.renderService
        var tungsten = Adjustments.neutral
        tungsten.stock = .tungsten

        func exported(_ adjustments: Adjustments) async throws -> CGImage {
            let data = try await service.export(url, adjustments, format: .jpeg)
            let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
            return try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        }
        let asShot = try TestRAW.grayCast(await service.image(url, .neutral, maxDimension: 900))
        let preview = try TestRAW.grayCast(await service.image(url, tungsten, maxDimension: 900))
        let export = try TestRAW.grayCast(await exported(tungsten))
        #expect(preview < asShot / 4, "gray cast \(preview) codes on the tungsten stock, \(asShot) as shot")
        #expect(abs(preview - export) <= 2, "preview \(preview), export \(export)")
        var userBalance = tungsten
        userBalance.whiteBalance = CameraWhiteBalance(temperature: SyntheticDNG.illuminantAKelvin, tint: 0)
        let corrected = try TestRAW.grayCast(await service.image(url, userBalance, maxDimension: 900))
        #expect(corrected <= 1, "gray cast \(corrected) codes at the user's 2856 K")
        #expect(corrected < preview, "the user's white balance replaces the film's")
    }
}

// MARK: Interactive RAW white balance (MOV-137)

extension RenderServiceTests {
    /// Each step of a white balance drag on the open photo matches a develop from the file
    /// (a service that hasn't opened it), without reading the file again.
    @Test func theOpenPhotoChangesWhiteBalanceWithoutReadingTheFileAgain() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestPhoto.anchoredRAW, fileExtension: "dng"))
        let service = library.renderService
        let fromTheFile = TestLibrary().renderService
        service.open(url)

        let asShot = try await service.image(url, .neutral, maxDimension: 1200)
        for kelvin in [3000.0, 3400, 4200, 9000] {
            let step = try await service.image(url, Self.whiteBalance(kelvin, tint: 12), maxDimension: 1200)
            let reference = try await fromTheFile.image(url, Self.whiteBalance(kelvin, tint: 12), maxDimension: 1200)
            #expect(TestPixels.rgba(step) == TestPixels.rgba(reference), "\(kelvin) K")
        }
        #expect(await service.fileReadCount == 1)
        #expect(await service.developCount == 5, "every step is a new develop of the kept decoder")
        #expect(await fromTheFile.fileReadCount == 4, "a photo that isn't open reads its file for each")

        let backToAsShot = try await service.image(url, .neutral, maxDimension: 1200)
        // Back at as shot is within 1e-6 of the untouched develop, not bit-exact (`RAWDecoder`).
        #expect(TestPixels.difference(backToAsShot, asShot).max <= 1)
        let untouched = try await fromTheFile.image(url, .neutral, maxDimension: 1200)
        #expect(TestPixels.rgba(asShot) == TestPixels.rgba(untouched), "the first develop is the file's own neutral")
        #expect(await service.fileReadCount == 1)
        #expect(await service.developCount == 6, "as shot again is developed, not looked up")
    }

    @Test func theOpenPhotoMeasuresItsExposureAnchorOnceAndExportsWithIt() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestPhoto.anchoredRAW, fileExtension: "dng"))
        let service = library.renderService
        service.open(url)

        _ = try await service.image(url, .neutral, maxDimension: 512)
        let anchor = try #require(service.exposureAnchor(url))
        #expect(anchor != 0)
        _ = try await service.image(url, Self.tungstenWhiteBalance, maxDimension: 512)
        #expect(service.exposureAnchor(url) == anchor)
        #expect(await service.exposureAnchorMeasurements == 1, "measured once and reported for the record (MOV-141)")

        let exported = try await service.export(url, Self.tungstenWhiteBalance, format: .jpeg)
        let exportedFresh = try await TestLibrary().renderService.export(url, Self.tungstenWhiteBalance, format: .jpeg)
        #expect(TestPixels.rgba(try Self.decoded(exported)) == TestPixels.rgba(try Self.decoded(exportedFresh)))
    }

    /// The export's full-size decode isn't held beside the editor's decoder.
    @Test func exportingTheOpenPhotoReleasesItsDecoderUntilTheNextPreview() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestRAW.tungstenTaggedAsDaylight, fileExtension: "dng"))
        let service = library.renderService
        service.open(url)

        _ = try await service.image(url, .neutral, maxDimension: 900)
        _ = try await service.export(url, Self.tungstenWhiteBalance, format: .jpeg)
        #expect(await service.keptDecoderURL == nil)
        _ = try await service.image(url, Self.tungstenWhiteBalance, maxDimension: 900)
        #expect(await service.keptDecoderURL == url)
    }

    @Test func onlyTheOpenPhotoKeepsADecoder() async throws {
        let library = TestLibrary()
        let first = library.store.url(for: try await library.store.add(TestRAW.tungstenTaggedAsDaylight, fileExtension: "dng"))
        let second = library.store.url(for: try await library.store.add(TestPhoto.anchoredRAW, fileExtension: "dng"))
        let jpeg = library.store.url(for: try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg"))
        let service = library.renderService

        _ = try await service.image(first, .neutral, maxDimension: 900)
        #expect(await service.keptDecoderURL == nil, "a photo nobody opened keeps none")

        service.open(first)
        _ = try await service.image(first, Self.tungstenWhiteBalance, maxDimension: 900)
        #expect(await service.keptDecoderURL == first)
        _ = try await service.image(second, .neutral, maxDimension: 300)
        #expect(await service.keptDecoderURL == first, "a thumbnail of another photo doesn't take it")

        service.open(second)
        _ = try await service.image(second, Self.tungstenWhiteBalance, maxDimension: 900)
        #expect(await service.keptDecoderURL == second, "one decoder: the newly opened photo's replaces it")

        service.open(jpeg)
        _ = try await service.image(jpeg, .neutral, maxDimension: 900)
        #expect(await service.keptDecoderURL == nil, "a photo that isn't RAW has no decoder")
        let reads = await service.fileReadCount
        _ = try await service.image(jpeg, .neutral, maxDimension: 1400)
        #expect(await service.fileReadCount == reads + 1, "its file is read once to develop, not again to look for a decoder")
    }

    @Test func closingOrForgettingThePhotoReleasesItsDecoder() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestRAW.tungstenTaggedAsDaylight, fileExtension: "dng"))
        let service = library.renderService

        service.open(url)
        _ = try await service.image(url, .neutral, maxDimension: 900)
        await service.close(url).value
        #expect(await service.keptDecoderURL == nil)

        service.open(url)
        _ = try await service.image(url, Self.tungstenWhiteBalance, maxDimension: 900)
        #expect(await service.keptDecoderURL == url)
        await service.forget(url)
        #expect(await service.keptDecoderURL == nil)
    }

    /// A close that lands after the photo was opened again (the editor reopened at once)
    /// leaves the new editor's decoder alone.
    @Test func aLateCloseDoesNotReleaseAReopenedPhoto() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestRAW.tungstenTaggedAsDaylight, fileExtension: "dng"))
        let service = library.renderService

        service.open(url)
        _ = try await service.image(url, .neutral, maxDimension: 900)
        let closing = service.close(url)
        service.open(url)
        await closing.value
        #expect(await service.keptDecoderURL == url)
    }

    /// A smaller preview of the open photo (its library thumbnail beside the editor) is resized
    /// from the kept decoder; only a larger one reads the file again.
    @Test func smallerPreviewsOfTheOpenPhotoReuseItsDecoder() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestRAW.tungstenTaggedAsDaylight, fileExtension: "dng"))
        let service = library.renderService
        service.open(url)

        _ = try await service.image(url, .neutral, maxDimension: 300)
        _ = try await service.image(url, Self.tungstenWhiteBalance, maxDimension: 200)
        #expect(await service.fileReadCount == 1)
        _ = try await service.image(url, Self.tungstenWhiteBalance, maxDimension: 300)
        #expect(await service.fileReadCount == 1)
        _ = try await service.image(url, Self.tungstenWhiteBalance, maxDimension: 600)
        #expect(await service.fileReadCount == 2, "a larger preview needs a larger decode")
    }

    @Test func asShotWhiteBalanceIsReadFromRAWFilesOnly() async throws {
        let library = TestLibrary()
        let raw = library.store.url(for: try await library.store.add(TestRAW.tungstenTaggedAsDaylight, fileExtension: "dng"))
        let jpeg = library.store.url(for: try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg"))
        let service = library.renderService

        let asShot = try #require(await service.asShotWhiteBalance(raw))
        #expect(abs(asShot.temperature - TestRAW.taggedKelvin) < TestRAW.asShotTemperatureTolerance)
        #expect(await service.asShotWhiteBalance(jpeg) == nil)
        #expect(await service.asShotWhiteBalance(library.folder.appending(path: "missing.dng")) == nil)
    }

    /// A digicam export goes through the camera's JPEG (`RenderIntent.export`); a preview of the same
    /// size doesn't. A forgotten intent in the export path renders the export like a preview and fails.
    @Test func digicamExportCarriesTheCameraJPEG() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestPhoto.detailedJPEG, fileExtension: "jpg"))
        let service = library.renderService
        /// Export against a preview at the photo's own size, both drawn into one RGBA8 Display P3 layout.
        func exportAgainstPreview(_ adjustments: Adjustments) async throws -> Double {
            let preview = try await service.image(url, adjustments, maxDimension: CGFloat(TestPhoto.detailedSize.width))
            let data = try await service.export(url, adjustments, format: .jpeg)
            let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
            let exported = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
            #expect(exported.width == preview.width && exported.height == preview.height)
            return try TestPixels.difference(TestPixels.redrawn(exported), TestPixels.redrawn(preview)).mean
        }
        var digicam = Adjustments.neutral
        (digicam.process, digicam.halation) = (.digicam, 1)
        let digicamGap = try await exportAgainstPreview(digicam)
        let filmGap = try await exportAgainstPreview(.neutral)
        #expect(digicamGap > 2 * filmGap, "export vs preview, mean codes: digicam \(digicamGap), film \(filmGap)")
    }
}

// MARK: Clipped-highlight estimate (MOV-148)

extension RenderServiceTests {
    /// The open photo's clipped light is measured once, as its own job on the service's actor (isolated by
    /// construction: `measureClippedLight` is an actor method, and the develop it counts in `fileReadCount` is too),
    /// after the first render that uses the estimate: that render uses the preview's own and points at the
    /// measurement, every later one (white balance steps included) uses the measured one without measuring again.
    /// Closing the photo drops it.
    @Test func theOpenPhotoMeasuresItsClippedLightOnce() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestPhoto.anchoredRAW, fileExtension: "dng"))
        let service = library.renderService
        service.open(url)

        let reads = await service.fileReadCount
        _ = try await service.image(url, .clippedHighlightEstimate, maxDimension: 1024)
        let measurement = try #require(service.clippedLightMeasurement(for: url), "the first render waits for it")
        await measurement.value
        let afterMeasuring = await service.fileReadCount
        #expect(afterMeasuring == reads + 2, "the preview's decoder, then the full-size develop on the actor")
        #expect(service.hasMeasuredClippedLight(url))
        var step = Adjustments.clippedHighlightEstimate
        for kelvin in [3000.0, 3400, 9000] {
            step.whiteBalance = CameraWhiteBalance(temperature: kelvin, tint: 0)
            #expect(try await service.refinableImage(url, step, maxDimension: 1024).refinement == nil, "used the measured light")
        }
        #expect(await service.clippedLightMeasurementCount == 1)

        await service.close(url).value
        #expect(!service.hasMeasuredClippedLight(url))
    }

    /// A photo that isn't open renders with its own clipped light, measuring nothing; once the open photo's is held,
    /// a thumbnail of the same edit and size is a different cache entry, so neither serves the other's render.
    @Test func thumbnailsKeyOnTheClippedLightTheyUsed() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestPhoto.anchoredRAW, fileExtension: "dng"))
        let service = library.renderService
        _ = try await service.image(url, .clippedHighlightEstimate, maxDimension: 512)
        #expect(service.clippedLightMeasurement(for: url) == nil && !service.hasMeasuredClippedLight(url))
        #expect(service.cachedThumbnail(url, .clippedHighlightEstimate, maxDimension: 512) != nil)

        service.open(url)
        _ = try await service.image(url, .clippedHighlightEstimate, maxDimension: 1024)
        await service.clippedLightMeasurement(for: url)?.value
        #expect(service.cachedThumbnail(url, .clippedHighlightEstimate, maxDimension: 512) == nil, "rendered with its own")
        _ = try await service.image(url, .clippedHighlightEstimate, maxDimension: 512)
        #expect(service.cachedThumbnail(url, .clippedHighlightEstimate, maxDimension: 512) != nil)
        #expect(service.cachedThumbnail(url, .neutral, maxDimension: 512) == nil)
    }

    /// Two views of the open photo (the editor and the Mac sidebar's thumbnail) render before the measurement lands:
    /// each render returns it, so whichever view renders again first, the other still refines (code review, MOV-148).
    @Test func everyViewOfTheOpenPhotoRefinesOnce() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestPhoto.anchoredRAW, fileExtension: "dng"))
        let service = library.renderService
        service.open(url)
        let editor = try await service.refinableImage(url, .clippedHighlightEstimate, maxDimension: 1024)
        let sidebar = try await service.refinableImage(url, .clippedHighlightEstimate, maxDimension: 512)
        let editorRefinement = try #require(editor.refinement)
        // The sidebar may already have the measured light (the measurement queued after the editor's render); either
        // way its refined render comes first and must not consume the editor's.
        await sidebar.refinement?.value
        #expect(try await service.refinableImage(url, .clippedHighlightEstimate, maxDimension: 512).refinement == nil)
        await editorRefinement.value
        #expect(try await service.refinableImage(url, .clippedHighlightEstimate, maxDimension: 1024).refinement == nil)
    }

    /// Closing the photo right after its first render with the estimate cancels the queued measurement: no full-size
    /// develop runs for a photo the editor already left (code review, MOV-148).
    @Test func closingCancelsTheMeasurement() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestPhoto.anchoredRAW, fileExtension: "dng"))
        let service = library.renderService
        service.open(url)
        let refinement = try #require(try await service.refinableImage(url, .clippedHighlightEstimate, maxDimension: 1024).refinement)
        let reads = await service.fileReadCount
        await service.close(url).value
        await refinement.value
        #expect(await service.fileReadCount == reads, "no full-size develop")
        #expect(!service.hasMeasuredClippedLight(url))
    }

    /// When the measurement lands on a cached preview, the measured light is attached without building the preview
    /// again (code review, MOV-148); closing the photo drops the previews that carry it, which the thumbnail cache
    /// no longer keys as measured.
    @Test func theMeasurementAttachesToTheCachedPreviewAndLeavesWithThePhoto() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestPhoto.anchoredRAW, fileExtension: "dng"))
        let service = library.renderService
        service.open(url)
        let first = try await service.refinableImage(url, .clippedHighlightEstimate, maxDimension: 1024)
        let built = await service.previewBuildCount
        await first.refinement?.value
        var warmer = Adjustments.clippedHighlightEstimate
        warmer.warmth = 0.2
        _ = try await service.image(url, warmer, maxDimension: 1024)
        #expect(await service.previewBuildCount == built, "attached to the cached preview")
        #expect(await service.cachedPreviewKeys.count == 1)

        await service.close(url).value
        #expect(await service.cachedPreviewKeys.isEmpty, "the preview with the measured light is gone")
        _ = try await service.image(url, warmer, maxDimension: 1024)
        #expect(await service.previewBuildCount == built + 1)
    }
}
