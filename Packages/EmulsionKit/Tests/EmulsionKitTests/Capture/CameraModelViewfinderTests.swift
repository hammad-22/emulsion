import CoreGraphics
import EmulsionCore
import Testing

@testable import EmulsionKit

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

        #expect(max(first.width, first.height) == 256)
        #expect(model.viewfinderTiming.meanRenderMilliseconds > 0)
        #expect(model.viewfinderTiming.framesPerSecond > 0)
    }

    @Test(.timeLimit(.minutes(1))) func recipeThumbnailsShareTheRunningViewfinderFeed() async throws {
        let library = TestLibrary()
        let model = library.camera()
        let warm = try TestLooks.curated(1)
        let quiet = try TestLooks.curated(2)
        let images = model.viewfinderImages(maxDimension: 256)
        let previews = model.recipePreviews(for: [warm, quiet])
        await model.start()
        defer { Task { await model.stop() } }

        var viewfinder = images.makeAsyncIterator()
        var tray = previews.makeAsyncIterator()
        let batch = try #require(await tray.next())
        let warmPreview = try #require(batch[warm.id])
        let quietPreview = try #require(batch[quiet.id])
        #expect(max(warmPreview.width, warmPreview.height) == 144)
        #expect(TestPixels.redOverBlue(warmPreview) > TestPixels.redOverBlue(quietPreview) + 9)

        let frame = try #require(await viewfinder.next())
        #expect(max(frame.width, frame.height) == 256)
        await model.select(.ultraWide)
        let previousColor = TestPixels.redOverBlue(warmPreview)
        var colorDifference = 0.0
        for _ in 0..<6 {
            let next = try #require(await tray.next())
            let updated = try #require(next[warm.id])
            colorDifference = max(colorDifference, abs(TestPixels.redOverBlue(updated) - previousColor))
            if colorDifference > 3 { break }
        }
        #expect(colorDifference > 3)

        await model.stop()
        while await tray.next() != nil {}
        await model.start()
        let resumed = model.recipePreviews(for: [warm])
        var resumedTray = resumed.makeAsyncIterator()
        let restartedBatch = try #require(await resumedTray.next())
        #expect(restartedBatch[warm.id] != nil)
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
        #expect(TestPixels.redOverBlue(after) > TestPixels.redOverBlue(before) + 9, "warmer after the change")
    }
}
