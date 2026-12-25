import CoreGraphics
import EmulsionCore
import Foundation
import Testing

@testable import EmulsionKit

/// What shared photo views render besides the plain edit (MOV-179): `standard` is the main app's render and caches.
@MainActor struct RenderVariantTests {
    static var coarseGrain: LabTuning {
        var tuning = LabTuning()
        tuning.grain.cellScale = 3
        return tuning
    }

    static func files(in folder: URL) -> [URL] {
        let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey])
        return (enumerator?.allObjects as? [URL] ?? []).filter { !$0.hasDirectoryPath }
    }

    @Test func theStandardVariantIsEmpty() {
        #expect(RenderVariant.standard.isStandard)
        #expect(RenderVariant().isStandard)
        #expect(!RenderVariant(tuning: Self.coarseGrain).isStandard)
        #expect(!RenderVariant(comparison: .init(adjustments: .init())).isStandard)
        #expect(!RenderVariant(isolating: .grain).isStandard)
        #expect(!RenderVariant(isolationGainStops: 1).isStandard)
    }

    @Test func onlyAFilmEditWithAnEffectAloneIsNotTheWholeEdit() {
        let film = Adjustments()
        let digicam = Adjustments.defaults(for: .digicam)
        let grainOnly = RenderVariant(isolating: .grain)
        #expect(!grainOnly.rendersWholeEdit(of: film))
        #expect(grainOnly.rendersWholeEdit(of: digicam))
        #expect(RenderVariant.standard.rendersWholeEdit(of: film))
        #expect(RenderVariant(tuning: Self.coarseGrain).rendersWholeEdit(of: film))
    }

    @Test func theStandardVariantIsTheCachedPlainRender() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg"))
        let service = library.renderService
        let plain = try await service.image(url, .init(), maxDimension: 300)
        let builds = await service.previewBuildCount
        let develops = await service.developCount

        let standard = try await service.refinableImage(url, .init(), maxDimension: 300, variant: .standard)
        #expect(standard.image === plain, "the same cached image")
        #expect(standard.refinement == nil)
        #expect(try await service.image(url, .init(), maxDimension: 300, variant: .standard) === plain)
        #expect(await service.previewBuildCount == builds)
        #expect(await service.developCount == develops)
        #expect(Self.files(in: library.thumbnailsFolder).count == 1)
    }

    @Test func aTunedVariantIsTheTunedRender() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg"))
        let service = library.renderService
        let tuned = try await service.image(url, .init(), maxDimension: 300, tuning: Self.coarseGrain)

        #expect(try await service.image(url, .init(), maxDimension: 300, variant: RenderVariant(tuning: Self.coarseGrain)) === tuned)
        #expect(service.cachedThumbnail(url, .init(), maxDimension: 300) == nil, "the main app's key is untouched")
    }

    @Test func anIsolatingVariantIsNeitherCachedNorStored() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg"))
        let service = library.renderService
        let grainOnly = RenderVariant(isolating: .grain, isolationGainStops: 3)

        let first = try await service.image(url, .init(), maxDimension: 300, variant: grainOnly)
        let again = try await service.image(url, .init(), maxDimension: 300, variant: grainOnly)
        #expect(await service.isolatedRenderCount == 2, "rendered again, not looked up")
        #expect(await service.previewBuildCount == 1, "from the one cached develop")
        #expect(Self.files(in: library.thumbnailsFolder).isEmpty, "no thumbnail written")
        #expect(service.cachedThumbnail(url, .init(), maxDimension: 300) == nil, "nothing kept under the edit's key")
        #expect(service.latestRender(url) == nil)
        #expect(TestPixels.difference(first, again).max == 0)

        let plain = try await service.image(url, .init(), maxDimension: 300)
        #expect(TestPixels.difference(plain, first).max > 0)
        #expect(service.cachedThumbnail(url, .init(), maxDimension: 300) === plain, "the edit's key holds the plain render")
    }

    /// The digicam process has no one-effect views (`Renderer.render(_:_:isolating:...)` is film only), so asking for one
    /// shows the ordinary render rather than failing.
    @Test func aDigicamEditIgnoresTheIsolatedEffect() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg"))
        let service = library.renderService
        let digicam = Adjustments.defaults(for: .digicam)
        let plain = try await service.image(url, digicam, maxDimension: 300)

        let grainOnly = try await service.refinableImage(
            url, digicam, maxDimension: 300, variant: RenderVariant(isolating: .grain, isolationGainStops: 3))
        #expect(grainOnly.image === plain, "the ordinary cached render")
        #expect(await service.isolatedRenderCount == 0)
    }

    /// The one-effect view of a photo is the same however many other renders of it run at once: built as one Core Image
    /// graph, the grain view moved by up to 10 codes when another service rendered the photo beside it (MOV-179).
    @Test func anIsolatedViewIsTheSameBesideOtherRenders() async throws {
        let grainOnly = RenderVariant(isolating: .grain, isolationGainStops: 3)
        var views: [CGImage] = []
        for _ in 0..<12 {
            let library = TestLibrary()
            let url = library.store.url(for: try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg"))
            let other = TestLibrary()
            let otherURL = other.store.url(for: try await other.store.add(TestPhoto.jpeg, fileExtension: "jpg"))
            let (service, otherService) = (library.renderService, other.renderService)
            async let beside = otherService.image(otherURL, .init(), maxDimension: 300)
            views.append(try await service.image(url, .init(), maxDimension: 300, variant: grainOnly))
            views.append(try await service.image(url, .init(), maxDimension: 300, variant: grainOnly))
            _ = try await beside
        }
        let differing = views.dropFirst().filter { TestPixels.difference(views[0], $0).max > 0 }.count
        #expect(differing == 0, "\(differing) of \(views.count - 1) views differ from the first")
    }

    @Test func aComparisonAloneRendersTheEditAsUsual() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg"))
        let service = library.renderService
        let plain = try await service.image(url, .init(), maxDimension: 300)
        let comparing = RenderVariant(comparison: .init(adjustments: .init(), tuning: Self.coarseGrain))
        #expect(try await service.image(url, .init(), maxDimension: 300, variant: comparing) === plain)
    }
}
