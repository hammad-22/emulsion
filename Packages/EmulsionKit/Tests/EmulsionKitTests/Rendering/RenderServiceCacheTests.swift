import Foundation
import Testing

@testable import EmulsionCore
@testable import EmulsionKit

/// What the render service keeps between renders and launches (MOV-163).
@MainActor
struct RenderServiceCacheTests {
    @Test func thumbnailsOnDiskSurviveARelaunch() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg"))
        let rendered = try await library.renderService.image(url, .init(), maxDimension: 300)

        let relaunched = library.reopened().renderService
        #expect(relaunched.cachedThumbnail(url, .init(), maxDimension: 300) == nil, "the main actor never reads the disk")
        let stored = try await relaunched.image(url, .init(), maxDimension: 300)

        #expect(await relaunched.developCount == 0)
        #expect(stored.width == rendered.width && stored.height == rendered.height)
        #expect(relaunched.cachedThumbnail(url, .init(), maxDimension: 300) === stored, "kept in memory once read")
    }

    @Test func aChangedEditOrFileMissesTheStoredThumbnail() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg"))
        _ = try await library.renderService.image(url, .init(), maxDimension: 300)
        var warmer = Adjustments()
        warmer.warmth = 0.5

        let relaunched = library.reopened().renderService
        _ = try await relaunched.image(url, warmer, maxDimension: 300)
        #expect(await relaunched.developCount == 1, "another edit")
        _ = try await relaunched.image(url, .init(), maxDimension: 400)
        #expect(await relaunched.developCount == 1, "another size within the step reuses the develop")

        try TestPhoto.detailedJPEG.write(to: url)
        let afterChange = library.reopened().renderService
        _ = try await afterChange.image(url, .init(), maxDimension: 300)
        #expect(await afterChange.developCount == 1, "the file changed")
    }

    @Test func forgettingAPhotoRemovesItsStoredThumbnails() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg"))
        let other = library.store.url(for: try await library.store.add(TestPhoto.detailedJPEG, fileExtension: "jpg"))
        _ = try await library.renderService.image(url, .init(), maxDimension: 300)
        _ = try await library.renderService.image(other, .init(), maxDimension: 300)

        await library.renderService.forget(url)

        let relaunched = library.reopened().renderService
        _ = try await relaunched.image(other, .init(), maxDimension: 300)
        #expect(await relaunched.developCount == 0)
        _ = try await relaunched.image(url, .init(), maxDimension: 300)
        #expect(await relaunched.developCount == 1)
    }

    @Test func storedThumbnailsAreTrimmedToTheirLimit() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestPhoto.detailedJPEG, fileExtension: "jpg"))
        let image = try await library.renderService.image(url, .init(), maxDimension: 300)
        let files = ThumbnailFiles(parent: library.thumbnailsFolder, byteLimit: Self.trimLimit)

        for seed in 0..<40 {
            var edit = Adjustments()
            edit.seed = Double(seed)
            files.keep(image, try #require(ThumbnailCache.Key(url, edit, maxDimension: 300)))
        }

        let stored = files.storedFiles()
        let bytes = stored.reduce(0) { $0 + $1.size }
        #expect(bytes <= Self.trimLimit)
        #expect(!stored.isEmpty, "trimming keeps the most recent")
    }

    /// The editor's renders of one preview share its halation glow, so an Exposure drag makes it once (MOV-187).
    @Test func anExposureDragReusesThePreviewsGlow() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg"))
        let service = library.renderService
        var edit = Adjustments()
        for step in 1...4 {
            edit.exposure = Double(step) / 4
            _ = try await service.image(url, edit, maxDimension: 1024)
        }

        let preview = try await service.negative(url, maxDimension: 1024, whiteBalance: nil, clippedLight: nil, measured: false)
        #expect(await service.developCount == 1)
        #expect(preview.glowCache?.reuseCount == 2, "the second step keeps the glow, the rest reuse it")
    }

    /// The glow follows white balance: after each change, and after the clipped light is measured there (`opened`), renders
    /// that reuse a glow equal a fresh service's, which has none to reuse (MOV-187, MOV-190).
    @Test(arguments: [false, true])
    func aWhiteBalanceDragRebuildsTheGlow(opened: Bool) async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestPhoto.anchoredRAW, fileExtension: "dng"))
        let service = library.renderService
        if opened { service.open(url) }
        var edit = Adjustments.clippedHighlightEstimate
        #expect(edit.halation > 0)
        for kelvin in [3000.0, 6500, 4000] {
            edit.whiteBalance = CameraWhiteBalance(temperature: kelvin, tint: 0)
            for exposure in [0, 0.25, 0.5] {
                edit.exposure = exposure
                _ = try await service.image(url, edit, maxDimension: 1024)
            }
            await service.clippedLightMeasurement(for: url)?.value
            var last: CGImage?
            for exposure in [0, 0.25, 0.5] {
                edit.exposure = exposure
                last = try await service.image(url, edit, maxDimension: 1024)
            }
            let preview = try await service.negative(
                url, maxDimension: 1024, whiteBalance: edit.whiteBalance, clippedLight: nil, measured: false)
            #expect(try #require(preview.glowCache).reuseCount > 0, "\(kelvin) K reuses its own glow")

            let fresh = TestLibrary().renderService
            if opened {
                fresh.open(url)
                _ = try await fresh.image(url, edit, maxDimension: 1024)
                await fresh.clippedLightMeasurement(for: url)?.value
            }
            let expected = try await fresh.image(url, edit, maxDimension: 1024)
            #expect(TestPixels.difference(try #require(last), expected).max == 0, "\(kelvin) K")
        }
    }

    @Test func editorPreviewsAreCappedInSize() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestPhoto.large, fileExtension: "jpg"))

        let preview = try await library.renderService.image(url, .init(), maxDimension: 5120)

        #expect(max(preview.width, preview.height) == Int(RenderService.maxPreviewDimension))
    }

    @Test func previewCacheStaysWithinItsByteBudget() async throws {
        let library = TestLibrary()
        let service = library.renderService
        // Two pairs of 4:3 previews total 135.75 MiB. The cache trims before the film render.
        let halfFloatRGBABytesPerPixel = 8
        var previewBytes: [Int] = []
        for _ in 0..<2 {
            let url = library.store.url(for: try await library.store.add(TestPhoto.large, fileExtension: "jpg"))
            for pixels in [2560, 2304] as [CGFloat] {
                let preview = try await service.negative(
                    url, maxDimension: pixels, whiteBalance: nil, clippedLight: nil, measured: false)
                previewBytes.append(Int(preview.size.width * preview.size.height) * halfFloatRGBABytesPerPixel)
            }
        }

        #expect(previewBytes.reduce(0, +) > RenderService.previewCacheBytes)
        let cachedBytes = await service.cachedPreviewBytes
        #expect(cachedBytes <= RenderService.previewCacheBytes)
        #expect(cachedBytes == previewBytes.dropFirst().reduce(0, +))
        #expect(await service.cachedPreviewKeys.count == 3)
    }

    private static let trimLimit = 256 << 10
}
