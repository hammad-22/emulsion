import CoreGraphics
import EmulsionCore
import Testing

@testable import EmulsionKit

#if os(iOS)
    import CoreMedia
#endif

@MainActor
struct CameraModelViewfinderTests {
    @Test func modelStreamsRenderedFramesAndTimesThem() async throws {
        let library = TestLibrary()
        let model = library.camera()
        model.recordsViewfinderTiming = true
        let images = model.viewfinderImages(maxDimension: 256)
        await model.start()

        var iterator = images.makeAsyncIterator()
        let first = try #require(await iterator.next())
        _ = await iterator.next()
        await model.stop()

        #expect(max(first.image.width, first.image.height) == 256)
        #expect(model.viewfinderTiming.meanRenderMilliseconds > 0)
        #expect(model.viewfinderTiming.framesPerSecond > 0)
    }

    @Test(.timeLimit(.minutes(1))) func recipeThumbnailsShareTheRunningViewfinderFeed() async throws {
        let library = TestLibrary()
        let source = MockCameraSource(automaticallyDeliversFrames: false)
        let model = library.camera(source)
        let warm = try TestLooks.curated(1)
        let quiet = try TestLooks.curated(2)
        var viewfinder = model.viewfinderImages(maxDimension: 256).makeAsyncIterator()
        var tray = model.recipePreviews(for: [warm, quiet]).makeAsyncIterator()
        await model.start()
        defer { Task { await model.stop() } }

        let first = try TestFrames.sample()
        await source.sendFrame(first)
        let batch = try #require(await tray.next())
        let warmPreview = try #require(batch[warm.id])
        let quietPreview = try #require(batch[quiet.id])
        #expect(max(warmPreview.width, warmPreview.height) == 216)
        #expect(TestPixels.redOverBlue(warmPreview) > TestPixels.redOverBlue(quietPreview) + 9)
        let frame = try #require(await viewfinder.next())
        #expect(max(frame.image.width, frame.image.height) == 256)

        await model.select(.ultraWide)
        let grey = try TestFrames.grey(width: 320, height: 240)
        let incoming = CameraFrame(pixelBuffer: grey.pixelBuffer, receivedAt: max(.now, first.receivedAt + .seconds(1)))
        await source.sendFrame(incoming)
        let updated = try #require(await tray.next())
        let updatedWarm = try #require(updated[warm.id])
        #expect(abs(TestPixels.redOverBlue(updatedWarm) - TestPixels.redOverBlue(warmPreview)) > 3)
        _ = try #require(await viewfinder.next())

        await model.stop()
        #expect(await tray.next() == nil)
        await model.start()
        var resumedTray = model.recipePreviews(for: [warm]).makeAsyncIterator()
        // Reopening needs no throttle wait, even on the same viewfinder stream.
        await source.sendFrame(incoming)
        let restartedBatch = try #require(await resumedTray.next())
        #expect(restartedBatch[warm.id] != nil)
        await source.finishFrames()
    }

    #if os(iOS)
        @Test func captureDropsSamplesFromBeforeTheNewZoom() {
            let delivery = FrameDelivery()
            let previous = CMTime(value: 19, timescale: 30)
            let handoff = CMTime(value: 20, timescale: 30)
            let incoming = CMTime(value: 21, timescale: 30)

            #expect(delivery.acceptsFrame(at: previous))
            delivery.discardFrames(before: handoff)
            #expect(!delivery.acceptsFrame(at: previous))
            #expect(delivery.acceptsFrame(at: incoming))
            delivery.discardFrames(before: nil)
            #expect(delivery.acceptsFrame(at: previous))
        }
    #endif

    @Test(.timeLimit(.minutes(1))) func switchedViewfinderFrameMatchesTheIncomingLens() async throws {
        let library = TestLibrary()
        let source = MockCameraSource(automaticallyDeliversFrames: false)
        let model = library.camera(source)
        await model.start()
        defer { Task { await model.stop() } }

        var iterator = model.viewfinderImages(maxDimension: 128).makeAsyncIterator()
        let wide = try TestFrames.grey(width: 320, height: 240)
        await source.sendFrame(wide)
        let outgoing = try #require(await iterator.next())
        #expect(outgoing.zoom?.lens == .wide)

        await model.select(.ultraWide)
        let ultraWide = try TestFrames.sample()
        await source.sendFrame(ultraWide)
        await source.finishFrames()
        let incoming = try #require(await iterator.next())
        #expect(incoming.zoom?.lens == .ultraWide)
        #expect(abs(TestPixels.redOverBlue(outgoing.image) - TestPixels.redOverBlue(incoming.image)) > 3)
        #expect(await iterator.next() == nil)
    }

    @Test func viewfinderGrainChangesEveryFrame() throws {
        let library = TestLibrary()
        library.settings.recipe = try TestLooks.curated(1)
        let model = library.camera()
        let seeds = (0..<1025).map { model.viewfinderLook(frameNumber: $0).seed }

        #expect(Set(seeds[..<1024]).count == 1024)
        #expect(seeds.allSatisfy { $0 >= 0 && $0 <= 1023 && $0 == $0.rounded() })
        var withoutSeed = model.viewfinderLook(frameNumber: 7)
        withoutSeed.seed = 0
        #expect(withoutSeed == model.recipe.adjustments, "everything else is the recipe")
    }

    @Test func recipeChangeReachesTheRunningViewfinder() async throws {
        let library = TestLibrary()
        library.settings.recipe = try TestLooks.curated(2)
        let model = library.camera()
        let images = model.viewfinderImages(maxDimension: 128)
        await model.start()
        defer { Task { await model.stop() } }
        var iterator = images.makeAsyncIterator()

        let before = try #require(await iterator.next())
        model.recipe = try TestLooks.curated(1)
        var after = before
        for _ in 0..<3 { after = try #require(await iterator.next()) }

        // Measured: red over blue rose by 16.7 codes, Quiet Color to Warm Light.
        #expect(TestPixels.redOverBlue(after.image) > TestPixels.redOverBlue(before.image) + 9, "warmer after the change")
    }
}
