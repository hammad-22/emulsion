import CoreGraphics
import EmulsionCore
import Foundation
import Testing

@testable import EmulsionKit
@testable import EmulsionLab

/// The lab's tuning through the render service (MOV-179): the main app's caches stay exactly as they were.
@MainActor struct RenderServiceLabTuningTests {
    static var coarseGrain: LabTuning {
        var tuning = LabTuning()
        tuning.grain.cellScale = 3
        return tuning
    }

    @Test func approvedTuningKeysAreTodays() throws {
        let url = URL(filePath: "/tmp/photo.jpg")
        let plain = try #require(ThumbnailCache.Key(url, .init(), maxDimension: 300))
        #expect(ThumbnailCache.Key(url, .init(), maxDimension: 300, tuning: .approved) == plain)
        #expect(plain.labTuning == nil)
        #expect(ThumbnailCache.Key(url, .init(), maxDimension: 300, tuning: Self.coarseGrain) != plain)
    }

    @Test func approvedTuningHitsTheSameCacheEntries() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg"))
        let service = library.renderService
        let plain = try await service.image(url, .init(), maxDimension: 300)
        let builds = await service.previewBuildCount

        let approved = try await service.image(url, .init(), maxDimension: 300, tuning: .approved)
        #expect(approved === plain, "the same thumbnail")
        #expect(service.cachedThumbnail(url, .init(), maxDimension: 300, tuning: .approved) === plain)
        #expect(await service.previewBuildCount == builds)
        let files = LabFixtures.files(in: library.thumbnailsFolder)
        #expect(files.count == 1)
    }

    @Test func aTunedRenderNeverPoisonsTheMainAppsCaches() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg"))
        let service = library.renderService

        let tuned = try await service.image(url, .init(), maxDimension: 300, tuning: Self.coarseGrain)
        #expect(service.cachedThumbnail(url, .init(), maxDimension: 300) == nil)
        #expect(service.cachedThumbnail(url, .init(), maxDimension: 300, tuning: Self.coarseGrain) === tuned)
        #expect(LabFixtures.files(in: library.thumbnailsFolder).isEmpty, "a tuned thumbnail is never stored on disk")

        let plain = try await service.image(url, .init(), maxDimension: 300)
        #expect(plain !== tuned)
        #expect(TestPixels.difference(plain, tuned).max > 0)
        #expect(LabFixtures.files(in: library.thumbnailsFolder).count == 1)

        _ = try await service.image(url, .init(), maxDimension: 1200, tuning: Self.coarseGrain)
        #expect(service.latestRender(url) == nil, "a tuned render never stands in for the main app's")
        #expect(service.latestRender(url, .init(), tuning: Self.coarseGrain) != nil)
        let editor = try await service.image(url, .init(), maxDimension: 1200)
        #expect(service.latestRender(url) === editor)
        await service.forget(url)
        #expect(service.latestRender(url, .init(), tuning: Self.coarseGrain) == nil)
    }

    @Test func aGrainTuningChangesTheRenderAndRepeatsExactly() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestPhoto.detailedJPEG, fileExtension: "jpg"))
        let service = library.renderService
        let approved = try await service.image(url, .init(), maxDimension: 1200)
        let tuned = try await service.image(url, .init(), maxDimension: 1200, tuning: Self.coarseGrain)
        let again = try await library.reopened().renderService.image(url, .init(), maxDimension: 1200, tuning: Self.coarseGrain)

        #expect(TestPixels.difference(approved, tuned).mean > 0.1)
        #expect(TestPixels.difference(tuned, again).max == 0)
    }

    @Test func theDigicamProcessSharesTheMainAppsCaches() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg"))
        let digicam = Adjustments.defaults(for: .digicam)
        let plain = try await library.renderService.image(url, digicam, maxDimension: 300)
        #expect(library.renderService.cachedThumbnail(url, digicam, maxDimension: 300, tuning: Self.coarseGrain) === plain)
    }

    /// The clip shares aren't rendered (`LabTuning.effective(for:)`), so moving only them stays on the approved path.
    @Test func onlyTheClipSharesRenderThroughTheApprovedPath() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg"))
        let service = library.renderService
        var shares = LabTuning()
        (shares.halation.highlightStartShare, shares.halation.highlightFullShare) = (0.6, 0.7)
        let plain = try await service.image(url, .init(), maxDimension: 300)
        #expect(try await service.image(url, .init(), maxDimension: 300, tuning: shares) === plain, "the approved cached image")
        #expect(service.cachedThumbnail(url, .init(), maxDimension: 300, tuning: shares) === plain)
        #expect(LabFixtures.files(in: library.thumbnailsFolder).count == 1, "one thumbnail, the approved one")

        let editor = try await service.image(url, .init(), maxDimension: 1200, tuning: shares)
        #expect(service.latestRender(url) === editor, "kept as the main app's stand-in")
        #expect(service.latestRender(url, .init(), tuning: shares) === editor)
    }

    @Test func aDigicamEditFindsItsStandInUnderAnyTuning() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg"))
        let service = library.renderService
        let digicam = Adjustments.defaults(for: .digicam)
        let rendered = try await service.image(url, digicam, maxDimension: 1200, tuning: Self.coarseGrain)
        #expect(service.latestRender(url, digicam, tuning: Self.coarseGrain) === rendered, "keyed as the render stored it")
        #expect(service.latestRender(url) === rendered)
        #expect(service.latestRender(url, .init(), tuning: Self.coarseGrain) == nil, "a film edit's tuning is its own")
    }

    @Test func anExportCarriesACommentOnlyWhenAsked() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg"))
        let plain = try await library.renderService.export(url, .init(), format: .jpeg)
        let approved = try await library.renderService.export(url, .init(), format: .jpeg, tuning: .approved)
        let commented = try await library.renderService.export(url, .init(), format: .jpeg, comment: "lab settings")

        #expect(plain == approved)
        #expect(LabFixtures.exifUserComment(plain) == nil)
        #expect(LabFixtures.exifUserComment(commented) == "lab settings")
    }
}
