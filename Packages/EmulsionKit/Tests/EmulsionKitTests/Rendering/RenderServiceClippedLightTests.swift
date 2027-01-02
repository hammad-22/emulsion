import EmulsionFixtures
import Foundation
import ImageIO
import Testing

@testable import EmulsionCore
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
        for exposure in [0.5, 1, -1] {
            step.exposure = exposure
            #expect(try await service.refinableImage(url, step, maxDimension: 1024).refinement == nil, "used the measured light")
        }
        #expect(await service.clippedLightMeasurementCount == 1)

        await service.close(url).value
        #expect(!service.hasMeasuredClippedLight(url))
    }

    /// The clipped light is measured at the white balance the photo develops at: after a change it is measured again
    /// (once the control rests), and the editor's render then equals one whose light was measured there, and the export.
    @Test func aWhiteBalanceChangeMeasuresTheClippedLightAgain() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestPhoto.anchoredRAW, fileExtension: "dng"))
        let service = library.renderService
        service.open(url)
        _ = try await service.image(url, .clippedHighlightEstimate, maxDimension: 1024)
        await service.clippedLightMeasurement(for: url)?.value
        var warm = Adjustments.clippedHighlightEstimate
        warm.whiteBalance = CameraWhiteBalance(temperature: 3000, tint: 0)

        let provisional = try await service.refinableImage(url, warm, maxDimension: 1024)
        let refinement = try #require(provisional.refinement, "measured at another white balance")
        await refinement.value
        let refined = try await service.refinableImage(url, warm, maxDimension: 1024)
        #expect(refined.refinement == nil)
        #expect(await service.clippedLightMeasurementCount == 2)

        let fresh = TestLibrary().renderService
        fresh.open(url)
        _ = try await fresh.image(url, warm, maxDimension: 1024)
        await fresh.clippedLightMeasurement(for: url)?.value
        let measuredThere = try await fresh.refinableImage(url, warm, maxDimension: 1024)
        #expect(measuredThere.refinement == nil)
        #expect(TestPixels.difference(refined.image, measuredThere.image).max == 0)

        // The glow the estimate adds (the render less the same render without it) moves to the export's, which develops
        // at full size and measures its own light. Measured (red excess over JPEG noise, codes summed): editor 850,
        // export 1086, the light held from as shot 10920. The remaining gap is the export's JPEG coding on this small
        // sum: at this size the editor develops the export's pixels, and before coding the two agree within 0.1% (MOV-190;
        // `PreviewExportGlowTests` compares a resized preview, uncoded).
        var plain = warm
        plain.highlightEnergyStops = 0
        let editorGlow = try await Self.glow(service.image(url, plain, maxDimension: 1024), refined.image)
        let provisionalGlow = try await Self.glow(service.image(url, plain, maxDimension: 1024), provisional.image)
        let exportGlow = try await Self.glow(Self.exported(service, url, plain), Self.exported(service, url, warm))
        #expect(
            abs(editorGlow - exportGlow) < 0.1 * abs(provisionalGlow - exportGlow),
            "editor \(editorGlow), held \(provisionalGlow), export \(exportGlow)")
    }

    /// Renders that may reuse a halation glow (MOV-187) equal a fresh service's single render, both while the light held is
    /// from the white balance before (MOV-190) and once it is measured again.
    @Test func aWhiteBalanceChangeRebuildsTheGlow() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestPhoto.anchoredRAW, fileExtension: "dng"))
        var warm = Adjustments.clippedHighlightEstimate
        warm.whiteBalance = CameraWhiteBalance(temperature: 3000, tint: 0)
        /// The last render of an exposure drag at `warm`, with the light held from as shot, then with its own.
        func renders(of service: RenderService, exposures: [Double]) async throws -> (held: CGImage, measured: CGImage) {
            service.open(url)
            for exposure in exposures {
                var asShot = Adjustments.clippedHighlightEstimate
                asShot.exposure = exposure
                _ = try await service.image(url, asShot, maxDimension: 1024)
                await service.clippedLightMeasurement(for: url)?.value
            }
            let gate = MeasurementGate(holding: .beforeDevelop)
            await service.setClippedLightMeasurementGate { await gate.pass($0) }
            func drag() async throws -> (image: CGImage, refinement: Task<Void, Never>?) {
                var last: (image: CGImage, refinement: Task<Void, Never>?)?
                for exposure in exposures {
                    var step = warm
                    step.exposure = exposure
                    last = try await service.refinableImage(url, step, maxDimension: 1024)
                }
                return try #require(last)
            }
            let held = try await drag()
            let refinement = try #require(held.refinement, "measured at another white balance")
            try await gate.held()
            await gate.release()
            await refinement.value
            let measured = try await drag()
            #expect(measured.refinement == nil)
            return (held.image, measured.image)
        }

        let service = library.renderService
        let reusing = try await renders(of: service, exposures: [0, 0.25, 0.5, 0.75])
        let preview = try await service.negative(
            url, maxDimension: 1024, whiteBalance: warm.whiteBalance, clippedLight: nil, measured: false)
        #expect(try #require(preview.glowCache).reuseCount > 0, "the drag reuses the glow")
        let fresh = try await renders(of: TestLibrary().renderService, exposures: [0.75])
        #expect(TestPixels.difference(reusing.held, fresh.held).max == 0)
        #expect(TestPixels.difference(reusing.measured, fresh.measured).max == 0)
        #expect(TestPixels.difference(reusing.held, reusing.measured).max > 0, "the light measured there changes the glow")
    }

    /// Red excess below this is JPEG coding, not glow (8-bit codes).
    private static let jpegNoiseCodes = 3.0

    /// The total red excess `with` adds over `without` above JPEG noise, in 8-bit codes.
    private static func glow(_ without: CGImage, _ with: CGImage) throws -> Double {
        let (a, b) = (TestPixels.rgba(try TestPixels.redrawn(without)), TestPixels.rgba(try TestPixels.redrawn(with)))
        return stride(from: 0, to: a.count, by: 4).reduce(0) { sum, i in
            let change = (0..<3).map { Double(b[i + $0]) - Double(a[i + $0]) }
            let excess = change[0] - (change[1] + change[2]) / 2
            return sum + (excess > Self.jpegNoiseCodes ? excess : 0)
        }
    }

    private static func exported(_ service: RenderService, _ url: URL, _ adjustments: Adjustments) async throws -> CGImage {
        let data = try await service.export(url, adjustments, format: .jpeg)
        return try #require(CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
    }

    /// A white balance drag measures the clipped light once, after it rests, not at every step, and its steps share one
    /// decoder.
    @Test func aWhiteBalanceDragMeasuresOnceItRests() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestPhoto.anchoredRAW, fileExtension: "dng"))
        let service = library.renderService
        service.open(url)
        _ = try await service.image(url, .clippedHighlightEstimate, maxDimension: 1024)
        await service.clippedLightMeasurement(for: url)?.value
        let reads = await service.fileReadCount
        // The steps arrive together, as a drag's do; each queued measurement cancels the one before it.
        let steps = stride(from: 4000.0, through: 6000, by: 500).map { kelvin in
            var step = Adjustments.clippedHighlightEstimate
            step.whiteBalance = CameraWhiteBalance(temperature: kelvin, tint: 0)
            return Task { try await service.refinableImage(url, step, maxDimension: 1024).refinement }
        }
        for step in steps { await (try await step.value)?.value }
        // The first step makes the preview's decoder again (the last measurement released it: one decoder at a time).
        #expect(await service.fileReadCount == reads + 2, "the preview's decoder, then one full-size develop")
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

    @Test func aThumbnailMadeWithAnotherWhiteBalancesLightIsNotKept() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestPhoto.anchoredRAW, fileExtension: "dng"))
        let service = library.renderService
        let (warm, gate) = try await Self.holdingAsShotLight(service, url)

        let borrowing = try await service.refinableImage(url, warm, maxDimension: 512)
        #expect(service.cachedThumbnail(url, warm, maxDimension: 512) == nil)

        let refinement = try #require(borrowing.refinement)
        try await gate.held()
        await gate.release()
        await refinement.value
        _ = try await service.image(url, warm, maxDimension: 512)
        #expect(service.cachedThumbnail(url, warm, maxDimension: 512) != nil, "made with its own light")
    }

    @Test func closingDropsPreviewsCarryingAnotherWhiteBalancesLight() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestPhoto.anchoredRAW, fileExtension: "dng"))
        let service = library.renderService
        let (warm, gate) = try await Self.holdingAsShotLight(service, url)
        let borrowing = try await service.refinableImage(url, warm, maxDimension: 1024)
        try await gate.held()
        await service.close(url).value
        await gate.release()
        await borrowing.refinement?.value

        let closed = try await service.image(url, warm, maxDimension: 1024)
        let fresh = try await TestLibrary().renderService.image(url, warm, maxDimension: 1024)
        #expect(TestPixels.difference(closed, fresh).max == 0)
        #expect(TestPixels.difference(borrowing.image, fresh).max > 0, "the borrowed light shows")
    }

    /// A library cell renders after the close cleared the light but before the release reached its previews.
    @Test func aRenderBeforeTheReleaseDoesNotUseTheClosedPhotosLight() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestPhoto.anchoredRAW, fileExtension: "dng"))
        let service = library.renderService
        let (warm, gate) = try await Self.holdingAsShotLight(service, url)
        let borrowing = try await service.refinableImage(url, warm, maxDimension: 512)
        try await gate.held()
        let release = RestGate()
        await service.setReleaseGate { await release.wait() }
        let closing = service.close(url)
        let closed = try await service.image(url, warm, maxDimension: 512)
        await release.release()
        await closing.value
        await gate.release()
        await borrowing.refinement?.value

        let fresh = try await TestLibrary().renderService.image(url, warm, maxDimension: 512)
        #expect(TestPixels.difference(closed, fresh).max == 0)
    }

    /// Opens `url` and measures its light as shot; an edit at another white balance, whose measurement waits at the gate.
    private static func holdingAsShotLight(
        _ service: RenderService, _ url: URL
    ) async throws -> (warm: Adjustments, gate: MeasurementGate) {
        service.open(url)
        _ = try await service.image(url, .clippedHighlightEstimate, maxDimension: 1024)
        await service.clippedLightMeasurement(for: url)?.value
        let gate = MeasurementGate(holding: .beforeDevelop)
        await service.setClippedLightMeasurementGate { await gate.pass($0) }
        var warm = Adjustments.clippedHighlightEstimate
        warm.whiteBalance = CameraWhiteBalance(temperature: 3000, tint: 0)
        return (warm, gate)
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

    /// Closing the photo while its measurement is held before the develop: no develop starts after the close and the
    /// result is dropped; held after the develop: the result is still dropped.
    @Test(arguments: [RenderService.ClippedLightMeasurementStage.beforeDevelop, .beforeKeeping])
    func closingCancelsTheMeasurement(heldAt stage: RenderService.ClippedLightMeasurementStage) async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestPhoto.anchoredRAW, fileExtension: "dng"))
        let service = library.renderService
        let gate = MeasurementGate(holding: stage)
        await service.setClippedLightMeasurementGate { await gate.pass($0) }
        service.open(url)
        let refinement = try #require(try await service.refinableImage(url, .clippedHighlightEstimate, maxDimension: 1024).refinement)
        try await gate.held()
        let reads = await service.fileReadCount
        await service.close(url).value
        await gate.release()
        await refinement.value
        #expect(await service.fileReadCount == reads, "no develop after the close")
        #expect(!service.hasMeasuredClippedLight(url))
    }

    /// The measurement's full-size develop never runs beside the open photo's kept decoder: one decoder at a time, as
    /// export does (Capy review of #74).
    @Test func theMeasurementReleasesTheKeptDecoderBeforeItsDevelop() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestPhoto.anchoredRAW, fileExtension: "dng"))
        let service = library.renderService
        let gate = MeasurementGate(holding: .beforeKeeping)
        await service.setClippedLightMeasurementGate { await gate.pass($0) }
        service.open(url)
        let refinement = try #require(try await service.refinableImage(url, .clippedHighlightEstimate, maxDimension: 1024).refinement)
        try await gate.held()
        #expect(await service.keptDecoderURL == nil, "the full-size develop ran with the preview's decoder kept")
        await gate.release()
        await refinement.value
        await service.setClippedLightMeasurementGate(nil)
        // Without the estimate, so no new measurement is queued to release it again.
        var warm = Adjustments()
        warm.whiteBalance = CameraWhiteBalance(temperature: 3000, tint: 0)
        _ = try await service.image(url, warm, maxDimension: 1024)
        #expect(await service.keptDecoderURL == url, "the next preview develop keeps one again")
    }

    /// A photo that isn't RAW keeps its marker through the measurement: its next preview develop reads the file once.
    @Test func theMeasurementKeepsANonRAWPhotosMarker() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestPhoto.jpeg, fileExtension: "jpg"))
        let service = library.renderService
        service.open(url)
        _ = try await service.image(url, .clippedHighlightEstimate, maxDimension: 1024)
        await service.clippedLightMeasurement(for: url)?.value
        let reads = await service.fileReadCount
        _ = try await service.image(url, .clippedHighlightEstimate, maxDimension: 512)
        #expect(await service.fileReadCount == reads + 1, "read again to learn it isn't RAW")
    }

    /// A thumbnail cached before the photo opened, at the editor's size, still queues the open photo's measurement
    /// (Capy review of #74: the cache hit returned no refinement, so the photo was never measured).
    @Test func aCachedThumbnailOfTheOpenPhotoQueuesItsMeasurement() async throws {
        let library = TestLibrary()
        let url = library.store.url(for: try await library.store.add(TestPhoto.anchoredRAW, fileExtension: "dng"))
        let service = library.renderService
        _ = try await service.image(url, .clippedHighlightEstimate, maxDimension: 512)
        #expect(service.cachedThumbnail(url, .clippedHighlightEstimate, maxDimension: 512) != nil)

        service.open(url)
        let refinement = try #require(
            try await service.refinableImage(url, .clippedHighlightEstimate, maxDimension: 512).refinement, "no measurement queued")
        await refinement.value
        #expect(service.hasMeasuredClippedLight(url))
        #expect(try await service.refinableImage(url, .clippedHighlightEstimate, maxDimension: 512).refinement == nil)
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

/// Holds the clipped-light measurement at one stage until released.
private actor MeasurementGate {
    let stage: RenderService.ClippedLightMeasurementStage
    private var arrived = false
    private var releaseWaiter: CheckedContinuation<Void, Never>?

    init(holding stage: RenderService.ClippedLightMeasurementStage) { self.stage = stage }

    func pass(_ reached: RenderService.ClippedLightMeasurementStage) async {
        guard reached == stage else { return }
        arrived = true
        await withCheckedContinuation { releaseWaiter = $0 }
    }

    /// Returns once the measurement waits at the stage; throws if it hasn't arrived within `limit`, so a measurement that
    /// never reaches the stage fails the test instead of hanging it.
    func held(within limit: Duration = .seconds(60)) async throws {
        let deadline = ContinuousClock.now + limit
        while !arrived {
            guard ContinuousClock.now < deadline else { throw StageNotReached(stage: stage) }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    struct StageNotReached: Error { let stage: RenderService.ClippedLightMeasurementStage }

    func release() {
        releaseWaiter?.resume()
        releaseWaiter = nil
    }
}
