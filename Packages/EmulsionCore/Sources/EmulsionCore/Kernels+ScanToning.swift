import CoreImage

extension Kernels {
    /// The displayed print `image` (working space) scan-toned at `amount` (kernel `scanToning`).
    func scanToned(_ image: CIImage, amount: Double) throws -> CIImage {
        try run(scanToning, image.extent, [image, amount])
    }
}
