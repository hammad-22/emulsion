import CoreImage

extension Kernels {
    /// The looks' grain on the printed picture (kernel `printGrain`): artistic, the owner's pick of 15 Nov 2026
    /// (docs/DECISIONS.md), with cells sized to the long edge. A preview smaller than its photo runs `printGrainPreview` instead.
    func printGrain(_ image: CIImage, amount: Double, seed: Double) throws -> CIImage {
        try run(printGrain, image.extent, [image, Self.printGrainParameters(image.extent, amount: amount, seed: seed)])
    }

    /// The grain kernels' `params`: amount, cell size in pixels, seed and the sub-pixel amplitude correction.
    static func printGrainParameters(_ extent: CGRect, amount: Double, seed: Double, cellScale: Double = 1) -> CIVector {
        printGrainParameters(longEdge: max(extent.width, extent.height), amount: amount, seed: seed, cellScale: cellScale)
    }

    static func printGrainParameters(longEdge: CGFloat, amount: Double, seed: Double, cellScale: Double = 1) -> CIVector {
        let cell = FilmLook.printGrainCell * cellScale * longEdge
        // Sub-pixel cells: the amplitude falls to what averaging the cells into a pixel would give.
        let correction = min(1, cell)
        return CIVector(x: amount, y: max(cell, 1), z: seed, w: correction)
    }
}
