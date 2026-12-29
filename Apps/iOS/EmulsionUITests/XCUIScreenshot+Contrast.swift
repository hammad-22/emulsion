import XCTest

extension XCUIScreenshot {
    // WCAG 2.2 success criterion 1.4.6 (AAA) for primary text.
    static let enhancedTextContrast = 7.0

    /// The WCAG contrast ratio between text and its background inside `frame`, in the screenshot's points.
    ///
    /// The background is the median pixel by luminance; the text is whichever end of the range lies
    /// further from it, with the outermost 0.2 % dropped as noise. Only meaningful where text covers
    /// less than half of `frame`, which holds for a label's own frame.
    func textContrast(in frame: CGRect) -> Double? {
        let bounds = CGRect(origin: .zero, size: image.size)
        let region = frame.intersection(bounds)
        guard !region.isEmpty else { return nil }
        // Drawing the image, rather than cropping its bitmap, applies the orientation it carries.
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        let crop = UIGraphicsImageRenderer(size: region.size, format: format).image { _ in
            image.draw(at: CGPoint(x: -region.minX, y: -region.minY))
        }
        guard let bitmap = crop.cgImage else { return nil }
        var pixels = [UInt8](repeating: 0, count: bitmap.width * bitmap.height * 4)
        guard
            let context = CGContext(
                data: &pixels, width: bitmap.width, height: bitmap.height, bitsPerComponent: 8, bytesPerRow: bitmap.width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.draw(bitmap, in: CGRect(x: 0, y: 0, width: bitmap.width, height: bitmap.height))
        let luminances = stride(from: 0, to: pixels.count, by: 4)
            .map { Self.relativeLuminance(red: pixels[$0], green: pixels[$0 + 1], blue: pixels[$0 + 2]) }
            .sorted()
        let noise = luminances.count / 500
        let background = luminances[luminances.count / 2]
        let darkest = luminances[noise]
        let lightest = luminances[luminances.count - 1 - noise]
        let text = lightest - background >= background - darkest ? lightest : darkest
        return (max(text, background) + 0.05) / (min(text, background) + 0.05)
    }

    /// WCAG 2.2 relative luminance of an sRGB color.
    private static func relativeLuminance(red: UInt8, green: UInt8, blue: UInt8) -> Double {
        func linear(_ value: UInt8) -> Double {
            let channel = Double(value) / 255
            return channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }
}
