import CoreImage
import Foundation
import simd

/// Core Image's origin is bottom-left; the map's first row is its top row, so cell (x, y) is image pixel
/// (x, height − 1 − y). `image` and `previewImage` are one pixel per cell; `image(over:)` scales it over a photo.
extension HighlightEnergyMap {
    /// The cells as float RGBA (light r, g, b relative to the clip level, lower-bound share), with no color space, for
    /// the true-light and halation kernels.
    public var image: CIImage {
        CIImage(
            bitmapData: values.withUnsafeBytes { Data($0) }, bytesPerRow: width * Self.channels * MemoryLayout<Float>.size,
            size: CGSize(width: width, height: height), format: .RGBAf, colorSpace: nil)
    }

    /// `image` scaled over `extent`, an image of the same light as the measured one at any size, sampled bilinearly with
    /// clamped edges: cell rows count from the bottom-left (a partial row is the top one), as `sampled(atPixelX:y:)`.
    func image(over extent: CGRect) -> CIImage { scaled(image, over: extent) }

    /// The lower-bound ceiling as a neutral light relative to the clip level in rgb (opaque), scaled over `extent` as
    /// `image(over:)`; nil without one.
    func lowerBoundCeilingImage(over extent: CGRect) -> CIImage? {
        lowerBoundCeilingStops.map { stops in
            let pixels = stops.flatMap { stop -> [Float] in
                let light = Float(exp2(Double(stop)))
                return [light, light, light, 1]
            }
            let cells = CIImage(
                bitmapData: pixels.withUnsafeBytes { Data($0) }, bytesPerRow: width * Self.channels * MemoryLayout<Float>.size,
                size: CGSize(width: width, height: height), format: .RGBAf, colorSpace: nil)
            return scaled(cells, over: extent)
        }
    }

    /// Halation adds light where the darkest frame saturated too. Not for a gain map or a bracket cut
    /// short of `Halation.saturatedLiftCeilingStops`, where the lift was not fitted.
    var liftsSaturatedLight: Bool { source == .darkFrame && hasLowerBounds && ceilingStops >= Halation.saturatedLiftCeilingStops }

    /// The light the darkest frame missed, relative to the clip level (opaque), scaled over `extent` as `image(over:)`:
    /// each cell's light × its lower-bound share × (2^`Halation.saturatedLiftStops` − 1) (`Halation.saturatedLift`), so 0
    /// in measured and in unmatched cells. Clamped so half float stays finite; `Halation.maxTrueLight` caps the sum.
    func saturatedLiftImage(over extent: CGRect) -> CIImage {
        let most = Halation.maxTrueLight
        let cells = image.premultiplyingAlpha().settingAlphaOne(in: image.extent)
            .lightScaled(by: exp2(Halation.saturatedLiftStops) - 1)
            .applyingFilter("CIColorClamp", parameters: ["inputMaxComponents": CIVector(x: most, y: most, z: most, w: 1)])
        return scaled(cells, over: extent)
    }

    private func scaled(_ cells: CIImage, over extent: CGRect) -> CIImage {
        let scaleX = extent.width / CGFloat(imageWidth) * CGFloat(block)
        let scaleY = extent.height / CGFloat(imageHeight) * CGFloat(block)
        return cells.clampedToExtent()
            .transformed(
                by: CGAffineTransform(scaleX: scaleX, y: scaleY).concatenating(
                    CGAffineTransform(translationX: extent.minX, y: extent.minY))
            ).cropped(to: extent)
    }

    /// A false-color debug picture in sRGB: black at the clip level or below, then deep blue, cyan, yellow, red and white
    /// up to `previewFullScaleStops` over it (the brightest channel of the cell's light); cells that are mostly a lower
    /// bound are tinted magenta.
    public var previewImage: CIImage {
        var pixels = [Float]()
        pixels.reserveCapacity(values.count)
        for y in 0..<height {
            for x in 0..<width {
                let (light, share) = cell(x: x, y: y)
                var color = Self.previewColor(stops: Self.stopsOverClip(light))
                if share > Self.previewLowerBoundShare { color = color * (1 - Self.previewTint) + Self.previewMagenta * Self.previewTint }
                pixels += [Float(color.x), Float(color.y), Float(color.z), 1]
            }
        }
        return CIImage(
            bitmapData: pixels.withUnsafeBytes { Data($0) }, bytesPerRow: width * Self.channels * MemoryLayout<Float>.size,
            size: CGSize(width: width, height: height), format: .RGBAf, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
    }

    /// Debug display choices (artistic): the ramp spans 12 stops; mostly-lower-bound cells are half magenta.
    private static let previewFullScaleStops = 12.0
    private static let previewLowerBoundShare = 0.5
    private static let previewTint = 0.5
    private static let previewMagenta = SIMD3<Double>(1, 0, 1)
    private static let previewRamp: [SIMD3<Double>] = [[0, 0, 0.5], [0, 1, 1], [1, 1, 0], [1, 0, 0], [1, 1, 1]]

    /// Stops of the brightest channel of `light` (relative to the clip level) over the clip level, 0 at or under it.
    static func stopsOverClip(_ light: SIMD3<Double>) -> Double { max(0, log2(max(light.max(), 1))) }

    static func previewColor(stops: Double) -> SIMD3<Double> {
        guard stops > 0 else { return .zero }
        let position = min(1, stops / previewFullScaleStops) * Double(previewRamp.count - 1)
        let lower = min(Int(position), previewRamp.count - 2)
        let t = position - Double(lower)
        return previewRamp[lower] * (1 - t) + previewRamp[lower + 1] * t
    }
}

extension CIImage {
    /// An opaque image's rgb times `factor`.
    func lightScaled(by factor: Double) -> CIImage {
        applyingFilter(
            "CIColorMatrix",
            parameters: [
                "inputRVector": CIVector(x: factor, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: factor, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: factor, w: 0),
            ])
    }
}
