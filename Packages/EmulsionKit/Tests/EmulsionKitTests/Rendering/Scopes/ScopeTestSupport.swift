import CoreGraphics
import Testing

/// Exact 8-bit sRGB charts, so every expected scope value can be worked out by hand.
enum ScopeChart {
    typealias Code = (red: UInt8, green: UInt8, blue: UInt8)

    static func image(width: Int, height: Int, space name: CFString = CGColorSpace.sRGB, _ code: (Int, Int) -> Code) throws -> CGImage {
        let space = try #require(CGColorSpace(name: name))
        let context = try #require(
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let bytes = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        for y in 0..<height {
            for x in 0..<width {
                let pixel = code(x, y)
                let start = (y * width + x) * 4
                (bytes[start], bytes[start + 1], bytes[start + 2], bytes[start + 3]) = (pixel.red, pixel.green, pixel.blue, 255)
            }
        }
        return try #require(context.makeImage())
    }

    /// 75% color bars, white to black.
    static let bars: [Code] = [
        (191, 191, 191), (191, 191, 0), (0, 191, 191), (0, 191, 0), (191, 0, 191), (191, 0, 0), (0, 0, 191), (0, 0, 0),
    ]

    /// Rec. 709 luminance weights. One typed step each: Swift 6.3 gives up on the sum as a single expression.
    static func luma(red: Double, green: Double, blue: Double) -> Double {
        let red: Double = 0.2126 * red
        let green: Double = 0.7152 * green
        let blue: Double = 0.0722 * blue
        return red + green + blue
    }

    static func pixel(_ image: CGImage, x: Int, y: Int) throws -> Code {
        let data = try #require(image.dataProvider?.data)
        let bytes = try #require(CFDataGetBytePtr(data))
        let start = y * image.bytesPerRow + x * image.bitsPerPixel / 8
        return (bytes[start], bytes[start + 1], bytes[start + 2])
    }
}
