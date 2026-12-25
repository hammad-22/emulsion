import CoreGraphics
import Foundation
import ImageIO
import simd

/// Decoded Display P3 frame in display codes (0–255) for whole-frame scan vs render measurement (MOV-175).
///
/// Pixels stay strictly in memory during measurement; reports emit aggregate numbers only.
public struct MeasuredFrame: Sendable {
    /// Default 35 mm full-frame long-edge width (mm) matching `FilmLook.frameWidthMillimetres`.
    public static let defaultFrameWidthMillimetres = 36.0

    public let name: String
    public let width: Int
    public let height: Int
    public let frameWidthMillimetres: Double
    /// Row-major Display P3 display codes in `[0, 255]`.
    public let codes: [SIMD3<Double>]
    /// Per pixel, the share of its light from pixels with any channel at the end of its range.
    let clippedShare: [Float]

    /// Codes at or beyond which a channel is clipped.
    private static let clippedCodes = (low: 1.0, high: 254.0)

    /// Film-plane millimetres per pixel along the frame's long edge.
    public var millimetresPerPixel: Double {
        frameWidthMillimetres / Double(max(width, height))
    }

    public init(
        name: String,
        width: Int,
        height: Int,
        frameWidthMillimetres: Double = defaultFrameWidthMillimetres,
        codes: [SIMD3<Double>]
    ) {
        self.init(
            name: name, width: width, height: height, frameWidthMillimetres: frameWidthMillimetres, codes: codes,
            clippedShare: codes.map { $0.min() <= Self.clippedCodes.low || $0.max() >= Self.clippedCodes.high ? 1 : 0 })
    }

    init(
        name: String, width: Int, height: Int, frameWidthMillimetres: Double, codes: [SIMD3<Double>], clippedShare: [Float]
    ) {
        precondition(width > 0 && height > 0, "MeasuredFrame requires positive dimensions")
        precondition(frameWidthMillimetres > 0 && frameWidthMillimetres.isFinite, "frameWidthMillimetres must be positive and finite")
        precondition(codes.count == width * height, "codes count must equal width * height")
        precondition(
            codes.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite },
            "MeasuredFrame codes must all be finite"
        )
        self.name = name
        self.width = width
        self.height = height
        self.frameWidthMillimetres = frameWidthMillimetres
        self.codes = codes
        self.clippedShare = clippedShare
    }

    /// Loads a full-resolution image into Display P3 display codes. EXIF orientation is ignored: no metric depends on it.
    public init(contentsOf url: URL, frameWidthMillimetres: Double = defaultFrameWidthMillimetres) throws {
        guard frameWidthMillimetres > 0 && frameWidthMillimetres.isFinite else {
            throw MeasureError.invalidFrameWidth(frameWidthMillimetres)
        }
        guard let data = try? Data(contentsOf: url), !Self.isCutOff(data),
            let source = CGImageSourceCreateWithData(data as CFData, nil),
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
            let space = CGColorSpace(name: CGColorSpace.displayP3)
        else {
            throw MeasureError.unreadableImage(url.path)
        }
        let (width, height) = (image.width, image.height)
        // 16 bits, so a 16-bit scan's shadow grain isn't rounded to whole codes.
        var rgba = [UInt16](repeating: 0, count: width * height * 4)
        let drawn = rgba.withUnsafeMutableBytes { buffer in
            guard
                let context = CGContext(
                    data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 16, bytesPerRow: width * 8,
                    space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue)
            else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { throw MeasureError.unreadableImage(url.path) }
        let codes = stride(from: 0, to: rgba.count, by: 4).map { i in
            let premultiplied = SIMD3(Double(rgba[i]), Double(rgba[i + 1]), Double(rgba[i + 2]))
            return simd_min(premultiplied * (255 / Double(max(rgba[i + 3], 1))), SIMD3(repeating: 255))
        }
        self.init(
            name: url.lastPathComponent, width: width, height: height, frameWidthMillimetres: frameWidthMillimetres, codes: codes)
    }

    /// Whether a JPEG or PNG ends before its end marker. ImageIO decodes such a file without an error (its status stays
    /// complete for all but small JPEGs) and fills the rest with one color, which would read as grainless film.
    private static func isCutOff(_ data: Data) -> Bool {
        func last(_ marker: [UInt8]) -> Data.Index? { data.range(of: Data(marker), options: .backwards)?.lowerBound }
        if data.starts(with: [0xFF, 0xD8]) {
            // End of image after the last start of scan: an embedded thumbnail's own markers come before the photo's scan.
            guard let end = last([0xFF, 0xD9]), let scan = last([0xFF, 0xDA]) else { return true }
            return end < scan
        }
        if data.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return last(Array("IEND".utf8)) == nil }
        return false
    }

    /// The long edge in pixels of the image at `url`, without decoding it.
    static func longEdge(of url: URL) throws -> Int {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? Int,
            let height = properties[kCGImagePropertyPixelHeight] as? Int
        else {
            throw MeasureError.unreadableImage(url.path)
        }
        return max(width, height)
    }

    /// Display P3 luma (Display P3 Y luminance coefficients) in display codes (0–255).
    static func luma(_ c: SIMD3<Double>) -> Double {
        0.2289745640697488 * c.x + 0.6917385218365064 * c.y + 0.079286914093745 * c.z
    }

    /// sRGB / Display P3 transfer decode from [0, 255] code to display-linear [0, 1].
    static func decodeChannel(_ code: Double) -> Double {
        let u = min(max(code / 255.0, 0.0), 1.0)
        return u <= 0.04045 ? u / 12.92 : pow((u + 0.055) / 1.055, 2.4)
    }

    /// Display-linear Display P3 luminance Y in [0, 1].
    static func linearLuminance(_ c: SIMD3<Double>) -> Double {
        let r = decodeChannel(c.x)
        let g = decodeChannel(c.y)
        let b = decodeChannel(c.z)
        return 0.2289745640697488 * r + 0.6917385218365064 * g + 0.079286914093745 * b
    }

    static func encodeChannel(_ linear: Double) -> Double {
        255 * (linear <= 0.0031308 ? 12.92 * linear : 1.055 * pow(linear, 1 / 2.4) - 0.055)
    }
}
