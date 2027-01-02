import CoreImage
import CoreVideo
import simd

extension simd_double3x3 {
    /// The three rows, as `simd_double3x3(rows:)` takes them (simd stores columns).
    var rows: [SIMD3<Double>] { (0..<3).map { r in SIMD3(self[0][r], self[1][r], self[2][r]) } }
}

extension CIVector {
    /// The matrix rows as kernel arguments, each with one extra value in its `w`.
    static func rows(of m: simd_double3x3, w: SIMD3<Double> = .zero) -> [CIVector] {
        zip(m.rows, [w.x, w.y, w.z]).map { CIVector($0, w: $1) }
    }

    convenience init(_ v: SIMD3<Double>, w: Double) { self.init(x: v.x, y: v.y, z: v.z, w: w) }

    convenience init(_ v: SIMD4<Double>) { self.init(x: v.x, y: v.y, z: v.z, w: v.w) }
}

extension CIImage {
    /// Each 2×2 block averaged into one pixel (bilinear sampling at the blocks' corners), as its own
    /// intermediate: Core Image would otherwise fold successive halvings into one sparse sample and
    /// drop small highlights.
    func halved() -> CIImage {
        transformed(by: CGAffineTransform(scaleX: 0.5, y: 0.5)).insertingIntermediate(cache: true)
    }

    /// Scaled bilinearly to fill `target`, its edges held; for images already smooth at the target's pixels.
    func stretched(to target: CGRect) -> CIImage {
        clampedToExtent().transformed(
            by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY)
                .concatenating(CGAffineTransform(scaleX: target.width / extent.width, y: target.height / extent.height))
                .concatenating(CGAffineTransform(translationX: target.minX, y: target.minY))
        ).cropped(to: target)
    }

    func lanczosScaled(by scale: CGFloat) -> CIImage {
        applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: scale, kCIInputAspectRatioKey: 1])
    }
}

extension CIContext {
    /// `image` rendered once into a half-float buffer that the returned image reads; extended-range values are kept.
    func renderedToBuffer(_ image: CIImage, colorSpace: CGColorSpace) throws -> CIImage {
        var buffer: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:], kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary
        let created = CVPixelBufferCreate(
            nil, Int(image.extent.width), Int(image.extent.height), kCVPixelFormatType_64RGBAHalf, attributes, &buffer)
        guard created == kCVReturnSuccess, let buffer else { throw EmulsionError.renderFailed }
        defer { clearCaches() }
        let destination = CIRenderDestination(pixelBuffer: buffer)
        destination.colorSpace = colorSpace
        // A render task reports a failed render, which `render(_:to:bounds:colorSpace:)` doesn't.
        try startTask(toRender: image, from: image.extent, to: destination, at: .zero).waitUntilCompleted()
        // Attached rather than passed as an option, which would hide the buffer from `CIImage.pixelBuffer`.
        CVBufferSetAttachment(buffer, kCVImageBufferCGColorSpaceKey, colorSpace, .shouldPropagate)
        return CIImage(cvPixelBuffer: buffer)
    }

    /// `image`'s pixels in `rect`, top row first.
    func floats(of image: CIImage, in rect: CGRect, colorSpace: CGColorSpace) throws -> [SIMD4<Float>] {
        var pixels = [SIMD4<Float>](repeating: .zero, count: Int(rect.width) * Int(rect.height))
        try pixels.withUnsafeMutableBytes { try read(image, in: rect, colorSpace: colorSpace, into: $0) }
        return pixels
    }

    /// `image`'s pixels in `rect` as float RGBA, top row first, into `bytes`.
    func read(_ image: CIImage, in rect: CGRect, colorSpace: CGColorSpace, into bytes: UnsafeMutableRawBufferPointer) throws {
        let (width, height) = (Int(rect.width), Int(rect.height))
        guard let base = bytes.baseAddress else { throw EmulsionError.renderFailed }
        let destination = CIRenderDestination(
            bitmapData: base, width: width, height: height, bytesPerRow: width * MemoryLayout<SIMD4<Float>>.stride, format: .RGBAf)
        destination.colorSpace = colorSpace
        // A render task reports a failed render, which `render(_:toBitmap:…)` doesn't.
        do {
            try startTask(toRender: image, from: rect, to: destination, at: .zero).waitUntilCompleted()
        } catch {
            // A caching context would hand the failed render's empty intermediates to the next one.
            clearCaches()
            throw error
        }
    }
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self { min(range.upperBound, max(range.lowerBound, self)) }
}
