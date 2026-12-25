import CoreGraphics
import Foundation

/// How many pixels fall in each cell of a scope: columns left to right, levels from the bottom up.
public struct ScopeDensity: Equatable, Sendable {
    public static let levels = 256

    public let columns: Int
    /// Column by column, `levels` counts each.
    public let counts: [UInt32]

    public subscript(column: Int, level: Int) -> Int { Int(counts[column * Self.levels + level]) }

    /// The trace as light on black. Each count is shown against `fullBrightness`, on a square-root scale so sparse
    /// detail stays visible.
    public func trace(red: Double, green: Double, blue: Double, fullBrightness: Double) -> CGImage? {
        let tint = [red, green, blue]
        var pixels = [UInt8](repeating: 255, count: columns * Self.levels * 4)
        for column in 0..<columns {
            for level in 0..<Self.levels {
                let brightness = min(1, (Double(self[column, level]) / fullBrightness).squareRoot())
                let start = ((Self.levels - 1 - level) * columns + column) * 4
                for channel in 0..<3 { pixels[start + channel] = UInt8((255 * brightness * tint[channel]).rounded()) }
            }
        }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let data = CGDataProvider(data: Data(pixels) as CFData) else {
            return nil
        }
        return CGImage(
            width: columns, height: Self.levels, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: columns * 4, space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: data, decode: nil,
            shouldInterpolate: true, intent: .defaultIntent)
    }
}
