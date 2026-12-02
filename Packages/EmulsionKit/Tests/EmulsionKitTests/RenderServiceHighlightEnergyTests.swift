import EmulsionCore
import Foundation
import Testing

@testable import EmulsionKit

/// Renders with stored highlight energy maps (MOV-158), on the night lamps captured with two dark frames.
@MainActor @Suite(.timeLimit(.minutes(10)))
struct RenderServiceHighlightEnergyTests {
    /// Night Glow: halation with the clipped-highlight estimate.
    private static func nightLook() throws -> Adjustments { try TestLooks.curated(3).adjustments }

    @Test func withTheSettingOffRendersAreTheSameBytesWithOrWithoutAMap() async throws {
        let library = TestLibrary()
        let photo = try await library.captureWithDarkFrames()
        let url = library.store.url(for: photo)
        try #require(photo.highlightMapFileName != nil, "the photo has a stored map")
        #expect(!library.settings.rendersMeasuredHighlights)
        let look = try Self.nightLook()

        let preview = try await library.renderService.image(url, look, maxDimension: 600)
        let thumbnail = try await library.renderService.image(url, look, maxDimension: 256)
        let export = try await library.renderService.export(url, look, format: .jpeg)
        let withoutMap = TestLibrary()
        let plainPreview = try await withoutMap.renderService.image(url, look, maxDimension: 600)
        let plainThumbnail = try await withoutMap.renderService.image(url, look, maxDimension: 256)
        let plainExport = try await withoutMap.renderService.export(url, look, format: .jpeg)

        #expect(TestPixels.rgba(preview) == TestPixels.rgba(plainPreview))
        #expect(TestPixels.rgba(thumbnail) == TestPixels.rgba(plainThumbnail))
        #expect(export == plainExport)
    }

    @Test func withTheSettingOnTheMapChangesTheNightRender() async throws {
        let library = TestLibrary()
        let photo = try await library.captureWithDarkFrames()
        let url = library.store.url(for: photo)
        let look = try Self.nightLook()
        let before = try await library.renderService.image(url, look, maxDimension: 600)

        library.settings.rendersMeasuredHighlights = true
        let measured = try await library.renderService.image(url, look, maxDimension: 600)
        let report = try #require(try await library.renderService.highlightEnergyReport(url, look))
        let compared = try await library.renderService.image(url, look, maxDimension: 600, usingMeasuredHighlights: false)

        let difference = TestPixels.difference(measured, before)
        print("MOV-158 Night Glow on nightLamps, measured vs estimate: max \(difference.max), mean \(difference.mean) codes; \(report)")
        #expect(difference.max > 0)
        #expect(report.measured > 0 && report.maxStops > 0)
        #expect(TestPixels.rgba(compared) == TestPixels.rgba(before), "the per-call override renders without the map")
    }

    /// Nothing rendered with the map (thumbnail cache, the editor's stand-in) is shown once the setting is off.
    @Test func turningTheSettingOffRendersAsIfThereWasNeverAMap() async throws {
        let library = TestLibrary()
        let photo = try await library.captureWithDarkFrames()
        try #require(photo.highlightMapFileName != nil, "the photo has a stored map")
        let url = library.store.url(for: photo)
        let look = try Self.nightLook()
        library.settings.rendersMeasuredHighlights = true
        let mapThumbnail = try await library.renderService.image(url, look, maxDimension: 256)
        let mapPreview = try await library.renderService.image(url, look, maxDimension: 600)
        #expect(library.renderService.latestRender(url).map(TestPixels.rgba) == TestPixels.rgba(mapPreview))

        library.settings.rendersMeasuredHighlights = false
        #expect(library.renderService.latestRender(url) == nil, "no stand-in rendered with the map")
        let thumbnail = try await library.renderService.image(url, look, maxDimension: 256)
        let preview = try await library.renderService.image(url, look, maxDimension: 600)
        let standIn = try #require(library.renderService.latestRender(url))
        let never = TestLibrary()
        let neverThumbnail = try await never.renderService.image(url, look, maxDimension: 256)
        let neverPreview = try await never.renderService.image(url, look, maxDimension: 600)

        #expect(TestPixels.rgba(mapThumbnail) != TestPixels.rgba(neverThumbnail), "the map changes this render")
        #expect(TestPixels.rgba(thumbnail) == TestPixels.rgba(neverThumbnail))
        #expect(TestPixels.rgba(preview) == TestPixels.rgba(neverPreview))
        #expect(TestPixels.rgba(standIn) == TestPixels.rgba(neverPreview))
    }

    @Test func thumbnailsRenderedBeforeTheSettingAreNotReused() async throws {
        let library = TestLibrary()
        let photo = try await library.captureWithDarkFrames()
        let url = library.store.url(for: photo)
        let look = try Self.nightLook()
        let plain = try await library.renderService.image(url, look, maxDimension: 256)

        library.settings.rendersMeasuredHighlights = true

        #expect(library.renderService.cachedThumbnail(url, look, maxDimension: 256) == nil)
        let measured = try await library.renderService.image(url, look, maxDimension: 256)
        #expect(TestPixels.rgba(measured) != TestPixels.rgba(plain))
    }

    /// The map is carried to the develop's white balance by a transform fitted once per white balance (MOV-158): a white
    /// balance drag of the open photo fits none per step, and one after it rests; meanwhile the last transform stands in
    /// and the render is not kept as that edit's thumbnail.
    @Test func aWhiteBalanceDragFitsTheTransformOnceItRests() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.captureWithDarkFrames())
        library.settings.rendersMeasuredHighlights = true
        let service = library.renderService
        var look = try Self.nightLook()
        look.grain = 0
        look.whiteBalance = CameraWhiteBalance(temperature: 3200, tint: 10)
        let rest = RestGate()
        await service.setWhiteBalanceFitGate { await rest.wait() }
        service.open(url)
        _ = try await service.image(url, look, maxDimension: 600)
        let first = await service.whiteBalanceFitCount
        #expect(first == 1, "the first render fits at once: \(first)")

        let steps = stride(from: 3400.0, through: 4200, by: 200).map { kelvin in
            var step = look
            step.whiteBalance = CameraWhiteBalance(temperature: kelvin, tint: 10)
            return step
        }
        var refinements = [Task<Void, Never>]()
        for step in steps {
            let render = try await service.refinableImage(url, step, maxDimension: 600)
            refinements += render.refinement.map { [$0] } ?? []
            #expect(service.cachedThumbnail(url, step, maxDimension: 600) == nil)
        }
        let during = await service.whiteBalanceFitCount
        #expect(during == 1, "no fit per step: \(during)")
        await rest.release()
        for refinement in refinements { await refinement.value }
        let rested = await service.whiteBalanceFitCount
        #expect(rested == 2, "one fit after the drag rests: \(rested)")
        let last = try #require(steps.last)
        let settled = try await service.refinableImage(url, last, maxDimension: 600)
        #expect(settled.refinement == nil)
        let report = try await service.highlightEnergyReport(url, last)
        let fits = await service.whiteBalanceFitCount
        print("MOV-158 drag: \(steps.count) steps, \(fits) fits; transform \(String(describing: report?.whiteBalanceTransform))")
        #expect(report?.whiteBalanceTransform.form == .coneDiagonal && fits == 2)
        await service.close(url).value
    }

    /// An export at the editor's white balance uses the transform the editor fitted, so they agree, and fits nothing more.
    @Test func anExportUsesTheEditorsTransform() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.captureWithDarkFrames())
        library.settings.rendersMeasuredHighlights = true
        let service = library.renderService
        var look = try Self.nightLook()
        look.whiteBalance = CameraWhiteBalance(temperature: 3200, tint: 10)
        _ = try await service.image(url, look, maxDimension: 600)
        _ = try await service.export(url, look, format: .jpeg)
        #expect(await service.whiteBalanceFitCount == 1)
    }
}

/// Holds every queued white balance fit until the test says the drag has rested.
private actor RestGate {
    private var released = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        guard !released else { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func release() {
        released = true
        for continuation in waiting { continuation.resume() }
        waiting = []
    }
}
