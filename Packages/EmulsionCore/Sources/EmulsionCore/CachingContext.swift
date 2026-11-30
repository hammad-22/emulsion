import CoreImage
import CoreVideo
import Synchronization

/// The renderer's caching context (MOV-147), used by one render at a time, each clearing the caches after itself:
/// Apple documents nothing about a clear during another thread's render, and concurrent develops with clears changed
/// their output (mechanism unconfirmed: MOV-166, docs/ENGINE.md). The app renders through it from one actor, so the
/// lock never waits there.
final class CachingContext: Sendable {
    private let context = CIContext(options: Renderer.contextOptions)
    private let lock = Mutex(())

    /// Runs `body` alone on the context, then clears the caches. Everything one render reads from the cache
    /// (the exposure anchor's two thumbnails share one decode) goes in one call.
    func render<Result>(_ body: (CIContext) throws -> Result) rethrows -> Result {
        try lock.withLock { _ in
            defer { context.clearCaches() }
            return try body(context)
        }
    }

    /// `image` rendered once into a half-float buffer that the returned image reads; extended-range values are kept.
    func renderedToBuffer(_ image: CIImage, colorSpace: CGColorSpace) throws -> CIImage {
        var buffer: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:], kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary
        let created = CVPixelBufferCreate(
            nil, Int(image.extent.width), Int(image.extent.height), kCVPixelFormatType_64RGBAHalf, attributes, &buffer)
        guard created == kCVReturnSuccess, let buffer else { throw EmulsionError.renderFailed }
        let destination = CIRenderDestination(pixelBuffer: buffer)
        destination.colorSpace = colorSpace
        // A render task reports a failed render, which `render(_:to:bounds:colorSpace:)` doesn't.
        _ = try render { try $0.startTask(toRender: image, from: image.extent, to: destination, at: .zero).waitUntilCompleted() }
        // Attached rather than passed as an option, which would hide the buffer from `CIImage.pixelBuffer`.
        CVBufferSetAttachment(buffer, kCVImageBufferCGColorSpaceKey, colorSpace, .shouldPropagate)
        return CIImage(cvPixelBuffer: buffer)
    }
}
