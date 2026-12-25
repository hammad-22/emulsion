import CoreGraphics
import EmulsionCore
import Foundation
import Testing

@testable import EmulsionKit
@testable import EmulsionLab

/// One effect shown alone through the render service (MOV-179): never cached, so the main app's renders can't read it.
@MainActor struct RenderServiceLabViewTests {
    @Test func everyViewModeButNormalIsolatesAnEffect() {
        #expect(LabViewMode.normal.isolatedEffect == nil)
        let isolated = LabViewMode.allCases.compactMap(\.isolatedEffect)
        #expect(Set(isolated) == Set(LabIsolatedEffect.allCases))
    }

    @Test func aNormalViewIsTheOrdinaryRender() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg"))
        let plain = try await library.renderService.image(url, .init(), maxDimension: 300)
        #expect(try await library.renderService.image(url, .init(), maxDimension: 300, variant: .standard) === plain)
    }

    @Test func anIsolatedViewDiffersFromTheRenderAndIsNotCached() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg"))
        let service = library.renderService
        let plain = try await service.image(url, .init(), maxDimension: 300)
        let files = LabFixtures.files(in: library.thumbnailsFolder)

        let grainOnly = try await service.image(
            url, .init(), maxDimension: 300, variant: RenderVariant(isolating: .grain, isolationGainStops: 3))
        #expect(grainOnly.dataProvider?.data != plain.dataProvider?.data)
        #expect((grainOnly.width, grainOnly.height) == (plain.width, plain.height))
        #expect(service.cachedThumbnail(url, .init(), maxDimension: 300) === plain, "the cached render is still the ordinary one")
        #expect(service.latestRender(url) !== grainOnly)
        #expect(LabFixtures.files(in: library.thumbnailsFolder) == files, "no thumbnail written for the view")
    }

    @Test func aOneEffectViewRefinesWhenTheClippedLightLands() async throws {
        let halationOnly = try await Self.beforeAndAfterTheMeasurement(RenderVariant(isolating: .halation))
        #expect(TestPixels.difference(halationOnly.first, halationOnly.refined).max > 0, "the view changed with the measured light")
        let normal = try await Self.beforeAndAfterTheMeasurement(nil)
        #expect(TestPixels.difference(normal.first, normal.refined).max > 0, "control: the ordinary render changed too")
    }

    @Test func aOneEffectViewWithoutTheEstimateHasNothingToRefine() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestPhoto.anchoredRAW, fileExtension: "dng"))
        library.renderService.open(url)
        let view = try await library.renderService.refinableImage(
            url, .neutral, maxDimension: Self.previewSmallerThanThePhoto, variant: RenderVariant(isolating: .halation))
        #expect(view.refinement == nil)
        await library.renderService.close(url).value
    }

    /// A preview smaller than the 384 px fixture: at the editor's 1024 the preview is the whole photo, so the measured
    /// light is its own and the render can't change (iOS: no byte changed; macOS: 1 code in 2 to 6 bytes, rounding).
    private static let previewSmallerThanThePhoto: CGFloat = 256

    /// `variant` (the ordinary render when nil) of the clipped-highlight estimate, before and after the open photo's
    /// clipped light is measured, from a service of its own so the first render is made without it.
    private static func beforeAndAfterTheMeasurement(_ variant: RenderVariant?) async throws -> (first: CGImage, refined: CGImage) {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestPhoto.anchoredRAW, fileExtension: "dng"))
        let service = library.renderService
        service.open(url)
        func image() async throws -> (image: CGImage, refinement: Task<Void, Never>?) {
            let size = previewSmallerThanThePhoto
            guard let variant else { return try await service.refinableImage(url, .clippedHighlightEstimate, maxDimension: size) }
            return try await service.refinableImage(url, .clippedHighlightEstimate, maxDimension: size, variant: variant)
        }
        let first = try await image()
        await (try #require(first.refinement, "made before the measurement")).value
        #expect(service.hasMeasuredClippedLight(url))
        let refined = try await image()
        #expect(refined.refinement == nil, "used the measured light")
        await service.close(url).value
        return (first.image, refined.image)
    }
}
