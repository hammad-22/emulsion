import EmulsionCore
import EmulsionFixtures
import Foundation
import ImageIO
import Testing

@testable import EmulsionKit

/// The open photo's measured clipped light (MOV-148); the measurement runs on the actor by construction.
extension RenderServiceTests {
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

    /// A photo whose measurement ended with no clipped light (here its full-size develop fails: the original is gone
    /// while its preview stays cached) renders once per request: there is nothing left to refine.
    @Test func aPhotoWithNoMeasuredLightIsNotRefinedAgain() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg"))
        let service = library.renderService
        _ = try await service.image(url, .clippedHighlightEstimate, maxDimension: 1024)
        try FileManager.default.removeItem(at: url)
        service.open(url)
        var step = Adjustments.clippedHighlightEstimate
        step.exposure = 0.5
        let first = try await service.refinableImage(url, step, maxDimension: 1024)
        await first.refinement?.value
        await service.clippedLightMeasurement(for: url)?.value
        #expect(!service.hasMeasuredClippedLight(url), "the full-size develop failed")

        for exposure in [0.5, 1] {
            step.exposure = exposure
            #expect(try await service.refinableImage(url, step, maxDimension: 1024).refinement == nil, "exposure \(exposure)")
        }
    }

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
