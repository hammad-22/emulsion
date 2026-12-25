import Testing

@testable import EmulsionUI

@MainActor @Suite struct FrameReadingTests {
    @Test func aLateMeasurementDoesNotReplaceANewerFrames() async throws {
        let reading = FrameReading<String>()
        let frame = try RenderedPhotoTests.pixel()
        let (started, start) = AsyncStream<Void>.makeStream()
        let (released, release) = AsyncStream<Void>.makeStream()
        let older = Task {
            await reading.update(frame) { _ in
                start.finish()
                for await _ in released {}
                return "older"
            }
        }
        for await _ in started {}
        await reading.update(frame) { _ in "newer" }
        release.finish()
        await older.value
        #expect(reading.value == "newer")
    }

    @Test func aFailedMeasurementClearsTheLastFramesReading() async throws {
        let reading = FrameReading<String>()
        let frame = try RenderedPhotoTests.pixel()
        await reading.update(frame) { _ in "first" }
        #expect(reading.value == "first" && !reading.failed)
        await reading.update(frame) { _ in throw CancellationError() }
        #expect(reading.value == nil && reading.failed)
        await reading.update(nil) { _ in "unused" }
        #expect(reading.value == nil && !reading.failed)
    }
}
