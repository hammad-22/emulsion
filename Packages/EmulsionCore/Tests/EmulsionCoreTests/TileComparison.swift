import CoreGraphics
import Foundation
import ImageIO

/// Tile-by-tile comparison of two renders of the same photo: the worst 256 px tile's mean |difference| in 8-bit
/// codes. A corrupted tile (MOV-147) scores 100 or more; renders of the same pipeline score under 1.
enum TileComparison {
    static let tileSize = 256
    /// Worst tile above which a render counts as corrupted.
    static let corruptionThreshold = 3.0

    /// The worst tile of `image` against `reference` and its origin (top-down pixels); nil when the sizes differ.
    static func worstTile(_ image: CGImage, against reference: CGImage) -> (codes: Double, x: Int, y: Int)? {
        guard image.width == reference.width, image.height == reference.height else { return nil }
        let a = pixels(image)
        let b = pixels(reference)
        let (width, height) = (image.width, image.height)
        var worst = (codes: 0.0, x: 0, y: 0)
        for ty in 0..<(height / tileSize) {
            for tx in 0..<(width / tileSize) {
                var sum = 0
                for y in (ty * tileSize)..<((ty + 1) * tileSize) {
                    let row = y * width * 4
                    for x in (tx * tileSize)..<((tx + 1) * tileSize) {
                        let i = row + x * 4
                        sum += abs(Int(a[i]) - Int(b[i])) + abs(Int(a[i + 1]) - Int(b[i + 1])) + abs(Int(a[i + 2]) - Int(b[i + 2]))
                    }
                }
                let mean = Double(sum) / Double(tileSize * tileSize * 3)
                if mean > worst.codes { worst = (mean, tx * tileSize, ty * tileSize) }
            }
        }
        return worst
    }

    /// A JPEG's decoded image.
    static func decoded(_ jpeg: Data) -> CGImage? {
        CGImageSourceCreateWithData(jpeg as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
    }

    private static func pixels(_ image: CGImage) -> [UInt8] {
        var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let space = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        data.withUnsafeMutableBytes { buffer in
            let context = CGContext(
                data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            context?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return data
    }
}
