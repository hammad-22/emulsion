import CoreImage

extension Kernels {
    /// The looks' grain on the printed picture (kernel `printGrain`): artistic, the owner's pick of 15 Nov 2026
    /// (docs/DECISIONS.md), with cells sized to the long edge so previews and exports carry the same grain.
    func printGrain(_ image: CIImage, amount: Double, seed: Double) throws -> CIImage {
        let extent = image.extent
        let cell = FilmLook.printGrainCell * max(extent.width, extent.height)
        // Sub-pixel cells: the amplitude falls to what averaging the cells into a pixel would give.
        let correction = min(1, cell)
        return try run(printGrain, extent, [image, CIVector(x: amount, y: max(cell, 1), z: seed, w: correction)])
    }
}
