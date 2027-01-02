import CoreGraphics
import CoreImage

extension Renderer {
    /// The finished `picture` framed; the picture itself when the framing changes nothing, so an uncropped photo renders
    /// exactly as without one.
    static func framed(_ picture: CIImage, _ framing: Framing) -> CIImage {
        guard framing != Framing() else { return picture }
        let extent = picture.extent
        let placement = framing.placement(of: extent.size)
        let toOrigin = CGAffineTransform(translationX: -extent.minX, y: -extent.minY)
        // Clamped so an edge pixel never blends with transparency.
        let source = placement.resamples ? picture.clampedToExtent() : picture
        return source.transformed(by: toOrigin.concatenating(placement.transform))
            .cropped(to: CGRect(origin: .zero, size: placement.size))
    }
}

extension Framing {
    /// `image`, a photo that isn't rendered by the engine (the original in Compare), framed as its render is; nil if it
    /// can't be drawn.
    public func applied(to image: CGImage) -> CGImage? {
        guard self != Framing() else { return image }
        let photo = CGSize(width: image.width, height: image.height)
        let placement = placement(of: photo)
        func canvas(_ space: CGColorSpace) -> CGContext? {
            CGContext(
                data: nil, width: Int(placement.size.width), height: Int(placement.size.height), bitsPerComponent: 8, bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        }
        guard let context = image.colorSpace.flatMap(canvas) ?? canvas(Renderer.outputSpace) else { return nil }
        context.interpolationQuality = placement.resamples ? .high : .none
        context.concatenate(placement.transform)
        context.draw(image, in: CGRect(origin: .zero, size: photo))
        return context.makeImage()
    }
}
