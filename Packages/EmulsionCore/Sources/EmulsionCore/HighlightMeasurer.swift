import CoreImage
import Foundation
import simd

/// Measures a photo's highlight energy map from dark frames developed like its main frame (MOV-158): register each to
/// the main frame, cross-calibrate it against the frame one step lighter, merge the true light, build the map, then
/// match lights that moved and apply the unmatched policy. Runs once per photo, off the preview path. See
/// docs/ENGINE.md, "Measured clipped highlights".
struct HighlightMeasurer {
    /// A frame developed at the measurement size, at the origin, in working-space light at its own exposure.
    struct Frame {
        let image: CIImage
        /// Where this frame's own develop clipped (`Negative.clipLevel`).
        let clipLevel: Double
        /// Nominal stops darker than the main frame; 0 for the main frame.
        let nominalStops: Double
    }

    /// The map is at most 1024 cells long (`HighlightEnergyMap.maxLongEdge`): measuring at twice that keeps blocks at
    /// 2 px or more, so no finer detail is decoded than the map can hold.
    static let measurementLongEdge: CGFloat = 2048
    /// A dark-frame pixel whose brightest channel reaches this share of its own clip level saturated.
    static let darkFrameSaturationShare = 0.98

    let kernels: Kernels

    struct Result {
        let map: HighlightEnergyMap
        let darkFrames: [HighlightMeasurementReport.DarkFrameResult]
        let shares: LightShares
    }

    /// The map of `main` measured from `darkFrames` (each fitted to the main frame's size first); `fullSizeScale` is the
    /// main frame's full size over the measurement size, for reporting shifts.
    func measure(main: Frame, darkFrames: [Frame], unmatched policy: UnmatchedPolicy, fullSizeScale: Double) throws -> Result {
        let extent = main.image.extent
        guard extent.origin == .zero, !extent.isEmpty, !darkFrames.isEmpty else { throw EmulsionError.renderFailed }
        var lighter = Exposure(pixels: try Kernels.floats(main.image), stops: 0, clipLevel: main.clipLevel)
        var exposures = [Exposure]()
        var results = [HighlightMeasurementReport.DarkFrameResult]()
        for frame in darkFrames.sorted(by: { $0.nominalStops < $1.nominalStops }) {
            let fitted = Self.fitted(frame.image, to: extent)
            let shift = try registrationShift(of: fitted, gain: exp2(frame.nominalStops), to: main.image, clipLevel: main.clipLevel)
            let pixels = try Kernels.floats(shift.map { Self.translated(fitted, by: $0) } ?? fitted)
            let calibration = Self.calibratedStops(
                lighter: lighter, darker: pixels, darkerClipLevel: frame.clipLevel, nominalStops: frame.nominalStops)
            let exposure = Exposure(pixels: pixels, stops: calibration.stops, clipLevel: frame.clipLevel)
            exposures.append(exposure)
            lighter = exposure
            results.append(
                HighlightMeasurementReport.DarkFrameResult(
                    nominalStops: frame.nominalStops, calibratedStops: calibration.stops, calibrationPixels: calibration.pixels,
                    registrationShiftX: (shift?.dx ?? 0) * fullSizeScale, registrationShiftY: (shift?.dy ?? 0) * fullSizeScale,
                    isRegistered: shift != nil))
        }
        let (trueLight, saturated) = Self.merged(exposures)
        let cells = try kernels.highlightEnergyCells(
            scene: main.image, trueLight: Self.image(trueLight, extent: extent), saturated: Self.image(saturated, extent: extent),
            clipLevel: main.clipLevel)
        let ceilingStops = exposures.last?.stops ?? 0
        let matched = Self.matched(cells, clipLevel: main.clipLevel, policy: policy)
        return Result(map: matched.map(source: .darkFrame, ceilingStops: ceilingStops), darkFrames: results, shares: matched.shares)
    }

    /// A frame's pixels (float RGBA, top row first) in its own scale, its calibrated stops under the main frame and the
    /// level its own develop clipped at.
    struct Exposure {
        let pixels: [Float]
        let stops: Double
        let clipLevel: Double

        var gain: Float { Float(exp2(stops)) }
        var saturationLevel: Float { Float(HighlightMeasurer.darkFrameSaturationShare * clipLevel) }
    }

    /// The true light per pixel from the least dark frame whose own pixel did not saturate, scaled to the main frame by
    /// its calibrated stops; where every frame saturated, the darkest one's, flagged saturated (1 in rgb). `exposures`
    /// run lightest first.
    static func merged(_ exposures: [Exposure]) -> (trueLight: [Float], saturated: [Float]) {
        guard let darkest = exposures.last else { return ([], []) }
        var trueLight = [Float](repeating: 1, count: darkest.pixels.count)
        var saturated = [Float](repeating: 1, count: darkest.pixels.count)
        for pixel in stride(from: 0, to: darkest.pixels.count, by: 4) {
            let chosen = exposures.first { brightest($0.pixels, pixel) < $0.saturationLevel } ?? darkest
            for c in 0..<3 { trueLight[pixel + c] = chosen.pixels[pixel + c] * chosen.gain }
            if brightest(chosen.pixels, pixel) < chosen.saturationLevel { for c in 0..<3 { saturated[pixel + c] = 0 } }
        }
        return (trueLight, saturated)
    }

    static func brightest(_ pixels: [Float], _ pixel: Int) -> Float { max(pixels[pixel], pixels[pixel + 1], pixels[pixel + 2]) }

    /// Float RGBA pixels (top row first) as an image over `extent`, with no color space: working-space light.
    static func image(_ pixels: [Float], extent: CGRect) -> CIImage {
        CIImage(
            bitmapData: pixels.withUnsafeBytes { Data($0) }, bytesPerRow: Int(extent.width) * 4 * MemoryLayout<Float>.size,
            size: extent.size, format: .RGBAf, colorSpace: nil)
    }

    /// `image` stretched over `extent` (both at the origin): a dark frame of another native size developed to the same
    /// long edge differs by at most a pixel.
    static func fitted(_ image: CIImage, to extent: CGRect) -> CIImage {
        guard image.extent != extent else { return image }
        let scale = CGAffineTransform(scaleX: extent.width / image.extent.width, y: extent.height / image.extent.height)
        return image.transformed(by: scale).clampedToExtent().cropped(to: extent)
    }

    /// `image` moved by `shift` pixels (bilinear), its edges repeated, over the same extent.
    static func translated(_ image: CIImage, by shift: CGVector) -> CIImage {
        image.clampedToExtent().transformed(by: CGAffineTransform(translationX: shift.dx, y: shift.dy)).cropped(to: image.extent)
    }
}
