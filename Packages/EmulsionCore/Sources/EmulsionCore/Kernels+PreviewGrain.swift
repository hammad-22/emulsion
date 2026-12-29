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
        let sampling = CIVector(x: reduction, y: CGFloat(Self.previewGrainSamples(cell: params.y / reduction)))
        return try run(printGrainPreview, image.extent, [image, params, sampling] + Self.printGrainLabShape(tuning))
    }

    /// Grid points per side of a preview pixel whose grain cells are `cell` preview pixels wide. The points sit at most
    /// `previewGrainSpacing` cells apart, so small previews don't alias; two at least, or the finest octave does.
    static func previewGrainSamples(cell: Double) -> Int {
        Int((1 / (previewGrainSpacing * cell)).rounded(.up)).clamped(to: 2...maxPreviewGrainSamples)
    }

    /// Measured: up to this the preview's σ stays within 10% of the shrunk export's (`PreviewGrainTests`).
    private static let previewGrainSpacing = 0.8
    /// Bounds the cost of a pixel; reached below about 190 px, where grain is invisible.
    private static let maxPreviewGrainSamples = 16
}
