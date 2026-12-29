import CoreImage

extension Kernels {
    /// The grain of a preview of a photo `photoLongEdge` long, as the full-size export shows it at this size (MOV-230): each
    /// pixel averages the grain of the export's own pixels under it (kernel `printGrainPreview`). An image at full size
    /// (nil, or no smaller) gets the export's grain itself.
    func printGrain(
        _ image: CIImage, photoLongEdge: CGFloat?, amount: Double, seed: Double, tuning: PrintGrainTuning
    ) throws -> CIImage {
        let longEdge = max(image.extent.width, image.extent.height)
        guard let photoLongEdge, photoLongEdge > longEdge else {
            return try printGrain(image, amount: amount, seed: seed, tuning: tuning)
        }
        let params = Self.printGrainParameters(
            longEdge: photoLongEdge, amount: amount, seed: tuning.seed(for: seed), cellScale: tuning.cellScale)
        let reduction = photoLongEdge / longEdge
        let sampling = CIVector(x: reduction, y: CGFloat(Self.previewGrainSamples(cell: params.y, reduction: reduction)))
        return try run(printGrainPreview, image.extent, [image, params, sampling] + Self.printGrainLabShape(tuning))
    }

    /// Grid points per side of a preview pixel that covers `reduction` × `reduction` of the photo's pixels, with grain cells
    /// `cell` of them wide: enough that small previews don't alias, but never a grid clearly finer than the photo's pixels,
    /// which would beat against them (patches of sharp and soft grain).
    static func previewGrainSamples(cell: Double, reduction: Double) -> Int {
        let enough = (reduction / (previewGrainSpacing * cell)).rounded(.up)
        let distinct = (reduction - previewGrainOverlap).rounded(.up)
        return Int(min(enough, distinct)).clamped(to: 1...maxPreviewGrainSamples)
    }

    // Measured against the shrunk export (`PreviewGrainTests`): σ within 10% at editor sizes and as even across the frame.
    /// The most cells between grid points.
    private static let previewGrainSpacing = 0.8
    /// How far the photo's pixels under a preview pixel may exceed the grid, per side.
    private static let previewGrainOverlap = 0.25
    /// Bounds the cost of a pixel; reached below about 190 px, where grain is invisible.
    private static let maxPreviewGrainSamples = 16
}
