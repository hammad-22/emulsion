import CoreGraphics
import Foundation

/// Tile-by-tile comparison of two renders of the same photo: each 256 px tile's mean |difference| per color channel in
/// 8-bit codes, partial tiles at the right and bottom edges included. A corrupted tile (MOV-147) scores 15 or more;
/// renders of the same pipeline score under 1.5.
enum TileComparison {
    static let tileSize = 256
    /// Worst tile above which a render counts as corrupted.
    static let corruptionThreshold = 3.0

    /// An image's 8-bit RGBA in Display P3, top-down.
    struct Pixels {
        let width: Int
        let height: Int
        let bytes: [UInt8]
    }

    static func pixels(_ image: CGImage) -> Pixels {
        var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let space = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        data.withUnsafeMutableBytes { buffer in
            let context = CGContext(
                data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            context?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return Pixels(width: image.width, height: image.height, bytes: data)
    }

    /// Every tile's mean |difference| and origin; nil when the sizes differ.
    static func tiles(_ a: Pixels, against b: Pixels) -> [(codes: Double, x: Int, y: Int)]? {
        guard a.width == b.width, a.height == b.height else { return nil }
        return stride(from: 0, to: a.height, by: tileSize).flatMap { y in
            stride(from: 0, to: a.width, by: tileSize).map { x in (meanDifference(a, b, x: x, y: y), x, y) }
        }
    }

    /// The worst tile of `image` against `reference`; nil when the sizes differ.
    static func worstTile(_ image: CGImage, against reference: CGImage) -> (codes: Double, x: Int, y: Int)? {
        tiles(pixels(image), against: pixels(reference))?.max { $0.codes < $1.codes }
    }

    /// The worst tile of one JPEG against another.
    static func worstTile(jpeg: Data, against reference: Data) throws -> (codes: Double, x: Int, y: Int) {
        guard let worst = worstTile(try ImageFile.read(jpeg), against: try ImageFile.read(reference)) else {
            throw ImageFileError(description: "the two images differ in size")
        }
        return worst
    }

    /// Origins of tiles over `corruptionThreshold`; one at the origin when the sizes differ.
    static func badTiles(_ a: Pixels, against b: Pixels) -> [CGPoint] {
        guard let tiles = tiles(a, against: b) else { return [.zero] }
        return tiles.filter { $0.codes > corruptionThreshold }.map { CGPoint(x: $0.x, y: $0.y) }
    }

    private static func meanDifference(_ a: Pixels, _ b: Pixels, x tileX: Int, y tileY: Int) -> Double {
        var sum = 0
        var count = 0
        for y in tileY..<min(tileY + tileSize, a.height) {
            let row = y * a.width * 4
            for x in tileX..<min(tileX + tileSize, a.width) {
                let i = row + x * 4
                sum +=
                    abs(Int(a.bytes[i]) - Int(b.bytes[i])) + abs(Int(a.bytes[i + 1]) - Int(b.bytes[i + 1]))
                    + abs(Int(a.bytes[i + 2]) - Int(b.bytes[i + 2]))
                count += 3
            }
        }
        return Double(sum) / Double(count)
    }
}
