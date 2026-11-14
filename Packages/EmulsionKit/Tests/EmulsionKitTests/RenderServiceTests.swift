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
    static var tungstenWhiteBalance: Adjustments {
        var adjustments = Adjustments.neutral
        adjustments.whiteBalance = CameraWhiteBalance(temperature: SyntheticDNG.illuminantAKelvin, tint: 0)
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
