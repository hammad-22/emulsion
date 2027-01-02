import XCTest

extension XCUIScreenshot {
    var isBlank: Bool {
        let side = 8
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let image = image.cgImage,
            let context = CGContext(
                data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return false }
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        return pixels.enumerated().allSatisfy { index, value in index % 4 == 3 || value == 0 }
    }

    /// From 0 for black to 1 for white, over the whole screenshot.
    var averageBrightness: Double? {
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let image = image.cgImage,
            let context = CGContext(
                data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return pixel.prefix(3).reduce(0) { $0 + Double($1) } / (3 * 255)
    }
}
