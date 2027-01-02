import CoreGraphics
import EmulsionCore
import Foundation
import Testing

@testable import EmulsionKit

/// Renders with stored highlight energy maps (MOV-158), on the night lamps captured with two dark frames. Serialized:
/// each test captures, measures and renders full size, and run side by side on CI's iOS Simulator (no GPU) they kept
/// the shared renderer busy long enough for `ViewfinderRenderTests` to hit its time limit.
@MainActor @Suite(.serialized, .timeLimit(.minutes(10)))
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

    /// Every photo's map stays registered, but only the open photo's and `keptHighlightMaps` others stay decoded; an
    /// evicted map is read again when a render needs it.
    @Test func decodedMapsAreBoundedAndAnEvictedOneIsReadAgain() async throws {
        let library = TestLibrary()
        let photo = try await library.captureWithDarkFrames()
        let url = library.store.url(for: photo)
        let file = try #require(library.store.highlightMapURL(for: photo))
        library.settings.rendersMeasuredHighlights = true
        let service = library.renderService
        let others = try (0..<(RenderService.keptHighlightMaps + 2)).map { i in
            let copy = library.folder.appending(path: "copy-\(i).dng")
            try FileManager.default.copyItem(at: url, to: copy)
            service.useHighlightMap(file, for: copy)
            return copy
        }
        service.open(url)
        #expect(service.highlightMap(storedFor: url) != nil)
        for other in others { #expect(service.highlightMap(storedFor: other) != nil) }
        let (decoded, reads) = service.highlightMaps.withLock { ($0.decodedCount, $0.reads) }
        #expect(decoded <= RenderService.keptHighlightMaps + 1, "decoded maps held: \(decoded)")
        _ = service.highlightMap(storedFor: url)
        #expect(service.highlightMaps.withLock { $0.reads } == reads, "the open photo's map is never evicted")

        let look = try Self.nightLook()
        let evicted = try await service.image(others[0], look, maxDimension: 256)
        #expect(service.highlightMaps.withLock { $0.reads } == reads + 1, "the evicted map is read again")
        let never = TestLibrary()
        never.renderService.rendersMeasuredHighlights = true
        never.renderService.useHighlightMap(file, for: others[0])
        let expected = try await never.renderService.image(others[0], look, maxDimension: 256)
        let plain = try await service.image(others[0], look, maxDimension: 256, usingMeasuredHighlights: false)
        #expect(TestPixels.rgba(evicted) == TestPixels.rgba(expected))
        #expect(TestPixels.rgba(evicted) != TestPixels.rgba(plain), "rendered with its map")
        await service.close(url).value
    }

    /// Review of PR 77: without the estimate (halation 0) a mapped preview reads its own clipped light, not the full-size
    /// one. Attaching the full-size light there was tried and made the 256 px preview much less like the export (Σ|Δ|
    /// 195009 codes against 83925 without it; 80375 for the same photo without a map): the full size's added light,
    /// averaged before the print, brightens the lamps' surroundings that the export prints dark. Kept as it is.
    @Test func aMappedPreviewAtHalationZeroAgreesWithItsExportAsAPlainOneDoes() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.captureWithDarkFrames())
        library.settings.rendersMeasuredHighlights = true
        let service = library.renderService
        var look = Adjustments.clippedHighlightEstimate
        (look.grain, look.halation) = (0, 0)
        service.open(url)
        let preview = try await service.refinableImage(url, look, maxDimension: 256)
        #expect(preview.refinement == nil, "no full-size clipped light without the estimate")
        let size = (preview.image.width, preview.image.height)
        let plainPreview = try await service.image(url, look, maxDimension: 256, usingMeasuredHighlights: false)
        let export = try await MeasuredPreviewExportTests.exported(service, url, look, size: size)
        library.settings.rendersMeasuredHighlights = false
        let plainExport = try await MeasuredPreviewExportTests.exported(service, url, look, size: size)
        await service.close(url).value

        let mapped = try Self.distance(preview.image, export)
        let plain = try Self.distance(plainPreview, plainExport)
        print("MOV-158 halation 0, 256 px preview vs export Σ|Δ| (8-bit codes): with the map \(mapped), without \(plain)")
        #expect(Double(mapped) < 1.1 * Double(plain))
    }

    /// Σ|Δ| of the color channels, 8-bit codes, both redrawn in Display P3.
    private static func distance(_ a: CGImage, _ b: CGImage) throws -> Int {
        let (x, y) = (TestPixels.rgba(try TestPixels.redrawn(a)), TestPixels.rgba(try TestPixels.redrawn(b)))
        return zip(x, y).enumerated().reduce(0) { sum, pair in
            pair.offset % 4 == 3 ? sum : sum + abs(Int(pair.element.0) - Int(pair.element.1))
        }
    }

    /// A render made while the photo's map is being measured is refined once the map is registered, so the editor and
    /// visible thumbnails don't keep unmapped pixels while an export uses the map.
    @Test func aRenderMadeBeforeTheMapLandsIsRefinedOnceItDoes() async throws {
        let library = TestLibrary()
        library.settings.rendersMeasuredHighlights = true
        library.settings.highlightBracket = .twoFrames
        let gate = RestGate()
        library.store.highlightMeasurementGate = { await gate.wait() }
        let camera = library.camera(MockCameraSource(canned: HighlightCaptures.nightLamps))
        await camera.start()
        await camera.capture()
        let photo = try #require(camera.lastCapture)
        let url = library.store.url(for: photo)
        let measurement = try #require(library.store.highlightMeasurement(of: photo.id))
        let service = library.renderService
        let look = try Self.nightLook()

        let early = try await service.refinableImage(url, look, maxDimension: 256)
        let cached = try await service.refinableImage(url, look, maxDimension: 256)
        await gate.release()
        let refinement = try #require(early.refinement, "a render made while its map is measured waits for it")
        #expect(cached.refinement != nil, "so does one found in the thumbnail cache")
        await refinement.value
        #expect(service.usesMeasuredHighlights(url))
        let refined = try await service.refinableImage(url, look, maxDimension: 256)
        #expect(refined.refinement == nil)
        #expect(TestPixels.rgba(refined.image) != TestPixels.rgba(early.image))
        await measurement.value
    }

    /// The open photo rendered at two white balances by two views (say the editor and a thumbnail of an earlier edit): a
    /// render at a fitted one leaves the other's queued fit alone. `RenderedPhoto` awaits a refinement once, so a
    /// cancelled fit would leave the thumbnail carried by the wrong transform.
    @Test func aRenderAtAFittedWhiteBalanceKeepsAnothersQueuedFit() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.captureWithDarkFrames())
        library.settings.rendersMeasuredHighlights = true
        let service = library.renderService
        var editor = try Self.nightLook()
        editor.halation = 0  // No clipped-light measurement, so only a fit can be a refinement.
        editor.whiteBalance = CameraWhiteBalance(temperature: 3200, tint: 0)
        var thumbnail = editor
        thumbnail.whiteBalance = CameraWhiteBalance(temperature: 6500, tint: 0)
        let rest = RestGate()
        await service.setWhiteBalanceFitGate { await rest.wait() }
        service.open(url)
        _ = try await service.image(url, editor, maxDimension: 256)

        let standIn = try await service.refinableImage(url, thumbnail, maxDimension: 256)
        editor.exposure = 0.1
        _ = try await service.image(url, editor, maxDimension: 256)
        await rest.release()
        await standIn.refinement?.value

        #expect(await service.whiteBalanceFitCount == 2, "the thumbnail's fit ran")
        #expect(try await service.refinableImage(url, thumbnail, maxDimension: 256).refinement == nil)
        await service.close(url).value
    }

    @Test func aFitCancelledByClosingRunsAfterReopening() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.captureWithDarkFrames())
        library.settings.rendersMeasuredHighlights = true
        let service = library.renderService
        var edit = try Self.nightLook()
        edit.halation = 0  // No clipped-light measurement, so only a fit can be a refinement.
        edit.whiteBalance = CameraWhiteBalance(temperature: 3200, tint: 0)
        let rest = RestGate()
        await service.setWhiteBalanceFitGate { await rest.wait() }
        service.open(url)
        _ = try await service.image(url, edit, maxDimension: 256)
        edit.whiteBalance = CameraWhiteBalance(temperature: 6500, tint: 0)
        _ = try await service.image(url, edit, maxDimension: 256)

        await service.close(url).value
        service.open(url)
        let standIn = try await service.refinableImage(url, edit, maxDimension: 256)
        await rest.release()
        await standIn.refinement?.value

        #expect(await service.whiteBalanceFitCount == 2)
        #expect(try await service.refinableImage(url, edit, maxDimension: 256).refinement == nil)
        await service.close(url).value
    }

    @Test func alternatingBetweenTwoWhiteBalancesFitsTwiceNotPerRender() async throws {
        let library = TestLibrary()
        library.settings.rendersMeasuredHighlights = true
        let photo = try await library.captureWithDarkFrames()
        let url = library.store.url(for: photo)
        let service = library.renderService
        let warm = CameraWhiteBalance(temperature: 3200, tint: 0)
        let cool = CameraWhiteBalance(temperature: 6500, tint: 0)
        var warmLook = try Self.nightLook()
        warmLook.whiteBalance = warm
        var coolLook = try Self.nightLook()
        coolLook.whiteBalance = cool

        // Vary exposure on each step so every render misses the thumbnail cache and exercises `attaching(...)`.
        for step in 0..<3 {
            warmLook.exposure = Double(step) * 0.1
            coolLook.exposure = Double(step) * 0.1
            _ = try await service.image(url, warmLook, maxDimension: 256)
            _ = try await service.image(url, coolLook, maxDimension: 256)
        }
        #expect(await service.whiteBalanceFitCount == 2, "each distinct white balance is fitted once and cached per photo")
        let map = try #require(library.store.highlightMapURL(for: photo))
        for look in [warmLook, coolLook] {
            let fresh = TestLibrary()
            fresh.settings.rendersMeasuredHighlights = true
            fresh.renderService.useHighlightMap(map, for: url)
            let fitted = try await fresh.renderService.image(url, look, maxDimension: 256)
            let kept = try await service.image(url, look, maxDimension: 256)
            #expect(TestPixels.rgba(kept) == TestPixels.rgba(fitted), "a kept transform renders as a new fit does")
        }

        // Fill to capacity (warm, cool, e0, e1), promote `warm` to MRU, then add `e2` to evict LRU (`cool`).
        let fillCount = RenderService.keptFitsPerPhoto - 2
        for i in 0..<fillCount {
            var other = warmLook
            other.whiteBalance = CameraWhiteBalance(temperature: 4000 + Double(i) * 400, tint: 0)
            other.exposure = 0.5
            _ = try await service.image(url, other, maxDimension: 256)
        }
        #expect(await service.whiteBalanceFitCount == RenderService.keptFitsPerPhoto)

        // Touch `warm` with fresh exposure → cache hit promotes `warm` ahead of `cool`.
        warmLook.exposure = 0.6
        _ = try await service.image(url, warmLook, maxDimension: 256)
        #expect(await service.whiteBalanceFitCount == RenderService.keptFitsPerPhoto)

        // One more distinct WB evicts LRU (`cool`), keeping promoted `warm`.
        var evictor = warmLook
        evictor.whiteBalance = CameraWhiteBalance(temperature: 5600, tint: 0)
        evictor.exposure = 0.7
        _ = try await service.image(url, evictor, maxDimension: 256)
        #expect(await service.whiteBalanceFitCount == RenderService.keptFitsPerPhoto + 1)

        // `warm` was promoted so it still hits; `cool` was evicted so it refits once.
        warmLook.exposure = 0.8
        _ = try await service.image(url, warmLook, maxDimension: 256)
        #expect(await service.whiteBalanceFitCount == RenderService.keptFitsPerPhoto + 1)

        coolLook.exposure = 0.8
        _ = try await service.image(url, coolLook, maxDimension: 256)
        #expect(await service.whiteBalanceFitCount == RenderService.keptFitsPerPhoto + 2)
    }
}

/// Holds every waiter (a queued white balance fit, a highlight measurement) until the test releases them.
actor RestGate {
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
