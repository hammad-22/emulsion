import CoreImage

/// The halation glow on its working grid (`Kernels.halationGlowGrid`), before it is scaled up over the image.
struct HalationGlow {
    /// One pixel per grid cell; the image's own pixels when they are coarser than the grid.
    var cells: CIImage
    /// Image pixels per cell edge, at least 1.
    let factor: Double
    let extent: CGRect

    /// The glow over the image, bilinear between cells.
    var overImage: CIImage {
        guard factor > 1 else { return cells }
        return cells.clampedToExtent()
            .transformed(
                by: CGAffineTransform(scaleX: factor, y: factor).concatenating(
                    CGAffineTransform(translationX: extent.minX, y: extent.minY))
            ).cropped(to: extent)
    }
}
