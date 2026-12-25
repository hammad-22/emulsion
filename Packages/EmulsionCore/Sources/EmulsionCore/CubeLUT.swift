import CoreImage
import simd

/// A 3D LUT in the `.cube` text format (docs/CONSTANTS.md, "CubeLUT").
package struct CubeLUT {
    let title: String
    let comments: [String]
    let size: Int
    /// `size`³ outputs, red changing fastest, then green, then blue.
    let values: [SIMD4<Float>]

    /// The LUT's inputs, 0…1 per channel, as a `size`² × `size` image without color matching: from the top left, in the
    /// order of `values`.
    static func inputs(size: Int) -> CIImage {
        let step = 1 / Float(size - 1)
        let inputs = (0..<size * size * size).map { index in
            SIMD4<Float>(Float(index % size) * step, Float(index / size % size) * step, Float(index / (size * size)) * step, 1)
        }
        return CIImage(
            bitmapData: inputs.withUnsafeBytes { Data($0) }, bytesPerRow: size * size * MemoryLayout<SIMD4<Float>>.stride,
            size: CGSize(width: size * size, height: size), format: .RGBAf, colorSpace: nil)
    }

    package var text: String {
        let header = ["TITLE \"\(title)\""] + comments.map { "# \($0)" } + ["LUT_3D_SIZE \(size)", "DOMAIN_MIN 0 0 0", "DOMAIN_MAX 1 1 1"]
        let rows = values.map { String(format: "%.6f %.6f %.6f", $0.x, $0.y, $0.z) }
        return (header + rows).joined(separator: "\n") + "\n"
    }
}
