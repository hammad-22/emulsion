import CoreGraphics
import EmulsionKit
import Testing

@Suite struct RGBHistogramTests {
    @Test func histogramSeparatesChannelsAndCountsEndpoints() async throws {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(
            CGContext(
                data: nil, width: 3, height: 1, bitsPerComponent: 8, bytesPerRow: 12,
                space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(red: 1, green: 0.5, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 3, height: 1))
        let image = try #require(context.makeImage())
        let result = try await RGBHistogram.measure(image)
        let pixel = try #require(await PreviewColor.sample(image, at: CGPoint(x: 2, y: 0)))
        #expect(pixel.red == 255 && pixel.green == 128 && pixel.blue == 0)
        #expect(result.channels.map { $0.reduce(0, +) } == [3, 3, 3])
        #expect(result.channels[0][255] == 3)
        #expect(result.channels[1][128] == 3)
        #expect(result.channels[2][0] == 3)
    }
}

extension RGBHistogramTests {
    @Test func supersededPreviewStillGetsItsHistogram() async throws {
        let context = try #require(
            CGContext(
                data: nil, width: 4, height: 2, bitsPerComponent: 8, bytesPerRow: 16,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let image = try #require(context.makeImage())
        let result = try await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await RGBHistogram.measure(image)
        }.value
        #expect(result.channels[0].reduce(0, +) == 8)
    }
}
