import XCTest

extension XCUIScreenshot {
    /// The WCAG contrast ratio between text and its background inside `frame`, in screen points.
    ///
    /// The background is the median pixel by luminance; the text is whichever end of the range lies
    /// further from it, with the outermost 0.2 % dropped as noise. Only meaningful where text covers
    /// less than half of `frame`, which holds for a label's own frame.
    func textContrast(in frame: CGRect) -> Double? {
        guard let screen = image.cgImage, image.size.width > 0 else { return nil }
        let scale = CGFloat(screen.width) / image.size.width
        let bounds = CGRect(x: 0, y: 0, width: screen.width, height: screen.height)
        let region = frame.applying(CGAffineTransform(scaleX: scale, y: scale)).integral.intersection(bounds)
        guard !region.isEmpty, let crop = screen.cropping(to: region) else { return nil }
        var pixels = [UInt8](repeating: 0, count: crop.width * crop.height * 4)
        guard
            let context = CGContext(
                data: &pixels, width: crop.width, height: crop.height, bitsPerComponent: 8, bytesPerRow: crop.width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.draw(crop, in: CGRect(x: 0, y: 0, width: crop.width, height: crop.height))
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
