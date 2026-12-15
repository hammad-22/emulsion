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
    }

    /// Loads a full-resolution image into Display P3 display codes (0–255), applying EXIF orientation so the frame is upright.
    public init(contentsOf url: URL, frameWidthMillimetres: Double = defaultFrameWidthMillimetres) throws {
        guard frameWidthMillimetres > 0 && frameWidthMillimetres.isFinite else {
            throw MeasureError.invalidFrameWidth(frameWidthMillimetres)
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else {
            throw MeasureError.unreadableImage(url.path)
        }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let rawOrientation = properties?[kCGImagePropertyOrientation] as? UInt32
        let orientation = rawOrientation.flatMap(CGImagePropertyOrientation.init(rawValue:)) ?? .up
        try self.init(
            name: url.lastPathComponent, cgImage: cgImage, orientation: orientation,
            frameWidthMillimetres: frameWidthMillimetres)
    }

    public init(
        name: String,
        cgImage: CGImage,
        orientation: CGImagePropertyOrientation = .up,
        frameWidthMillimetres: Double = defaultFrameWidthMillimetres
    ) throws {
        guard frameWidthMillimetres > 0 && frameWidthMillimetres.isFinite else {
            throw MeasureError.invalidFrameWidth(frameWidthMillimetres)
        }
        let srcWidth = cgImage.width
        let srcHeight = cgImage.height
        guard srcWidth > 0, srcHeight > 0 else { throw MeasureError.unreadableImage(name) }
        guard let space = CGColorSpace(name: CGColorSpace.displayP3) else {
            throw MeasureError.unreadableImage(name)
        }

        let swapsAxes = Self.swapsDimensions(orientation)
        let outWidth = swapsAxes ? srcHeight : srcWidth
        let outHeight = swapsAxes ? srcWidth : srcHeight

        var rgba = [UInt8](repeating: 0, count: outWidth * outHeight * 4)
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard
            let context = CGContext(
                data: &rgba,
                width: outWidth,
                height: outHeight,
                bitsPerComponent: 8,
                bytesPerRow: outWidth * 4,
                space: space,
                bitmapInfo: bitmapInfo
            )
        else {
            throw MeasureError.unreadableImage(name)
        }
        context.concatenate(Self.orientationTransform(orientation, sourceWidth: srcWidth, sourceHeight: srcHeight))
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: srcWidth, height: srcHeight))

        var codes: [SIMD3<Double>] = []
        codes.reserveCapacity(outWidth * outHeight)
        for i in stride(from: 0, to: rgba.count, by: 4) {
            let alpha = rgba[i + 3]
            if alpha == 255 || alpha == 0 {
                codes.append(SIMD3(Double(rgba[i]), Double(rgba[i + 1]), Double(rgba[i + 2])))
            } else {
                let invAlpha = 255.0 / Double(alpha)
                codes.append(
                    SIMD3(
                        min(255.0, Double(rgba[i]) * invAlpha),
                        min(255.0, Double(rgba[i + 1]) * invAlpha),
                        min(255.0, Double(rgba[i + 2]) * invAlpha)
                    ))
            }
        }
        self.init(
            name: name, width: outWidth, height: outHeight, frameWidthMillimetres: frameWidthMillimetres, codes: codes)
    }

    private static func swapsDimensions(_ orientation: CGImagePropertyOrientation) -> Bool {
        switch orientation {
        case .left, .leftMirrored, .right, .rightMirrored: true
        default: false
        }
    }

    /// Affine transform mapping source `(0..srcW, 0..srcH)` into upright `(0..outW, 0..outH)` CGContext coordinates.
    private static func orientationTransform(
        _ orientation: CGImagePropertyOrientation, sourceWidth: Int, sourceHeight: Int
    ) -> CGAffineTransform {
        let w = CGFloat(sourceWidth)
        let h = CGFloat(sourceHeight)
        switch orientation {
        case .up: return .identity
        case .upMirrored: return CGAffineTransform(translationX: w, y: 0).scaledBy(x: -1, y: 1)
        case .down: return CGAffineTransform(translationX: w, y: h).rotated(by: .pi)
        case .downMirrored: return CGAffineTransform(translationX: 0, y: h).scaledBy(x: 1, y: -1)
        case .leftMirrored: return CGAffineTransform(translationX: h, y: w).rotated(by: .pi / 2).scaledBy(x: 1, y: -1)
        case .right: return CGAffineTransform(translationX: 0, y: w).rotated(by: -.pi / 2)
        case .rightMirrored: return CGAffineTransform(rotationAngle: .pi / 2).scaledBy(x: -1, y: 1)
        case .left: return CGAffineTransform(translationX: h, y: 0).rotated(by: .pi / 2)
        }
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
}
