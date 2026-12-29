import Accelerate
import CoreGraphics
import Foundation

/// Channel frequencies in an sRGB preview, ordered red, green, blue.
public struct RGBHistogram: Sendable {
    public let channels: [[Int]]

    /// Finish even after cancellation because the viewer still presents superseded frames during drags.
    @concurrent public static func measure(_ image: CGImage) async throws -> Self {
        // Bound conversion cost even at 4× zoom. The sample always comes from the displayed frame.
        let scale = min(1, 512.0 / Double(max(image.width, image.height)))
        let width = max(1, Int((Double(image.width) * scale).rounded()))
        let height = max(1, Int((Double(image.height) * scale).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
            let bytes = context.data
        else { throw CocoaError(.coderInvalidValue) }
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var buffer = vImage_Buffer(
            data: bytes, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: context.bytesPerRow)
        let bins = 256
        var counts = [vImagePixelCount](repeating: 0, count: 4 * bins)
        let status = withExtendedLifetime(context) {
            counts.withUnsafeMutableBufferPointer { storage in
                var planes = (0..<4).map { storage.baseAddress?.advanced(by: $0 * bins) }
                return vImageHistogramCalculation_ARGB8888(&buffer, &planes, vImage_Flags(kvImageNoFlags))
            }
        }
        guard status == kvImageNoError else { throw CocoaError(.coderInvalidValue) }
        return Self(
            channels: (0..<3).map { channel in
                counts[(channel * bins)..<((channel + 1) * bins)].map { Int($0) }
            })
    }
}

/// A single pixel of the displayed frame, converted into the histogram's color space.
public struct PreviewColor: Sendable {
    public let red: UInt8
    public let green: UInt8
    public let blue: UInt8

    @concurrent public static func sample(_ image: CGImage, at pixel: CGPoint) async -> Self? {
        guard !Task.isCancelled,
            let sample = image.cropping(to: CGRect(x: floor(pixel.x), y: floor(pixel.y), width: 1, height: 1)),
            let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
        else { return nil }
        context.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        guard let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        return withExtendedLifetime(context) { Self(red: bytes[0], green: bytes[1], blue: bytes[2]) }
    }
}
