import CoreGraphics
import Testing

@testable import EmulsionUI

@MainActor @Suite struct FrameReadingTests {
    private static func frame() throws -> CGImage {
        let context = try #require(
            CGContext(
                data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        return try #require(context.makeImage())
    }

    @Test func aLateMeasurementDoesNotReplaceANewerFrames() async throws {
        let reading = FrameReading<String>()
        let frame = try Self.frame()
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
        let frame = try Self.frame()
        await reading.update(frame) { _ in "first" }
        #expect(reading.value == "first" && !reading.failed)
        await reading.update(frame) { _ in throw CancellationError() }
        #expect(reading.value == nil && reading.failed)
        await reading.update(nil) { _ in "unused" }
        #expect(reading.value == nil && !reading.failed)
    }
}
