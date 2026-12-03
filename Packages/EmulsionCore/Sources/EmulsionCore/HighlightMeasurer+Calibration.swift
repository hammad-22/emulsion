import Foundation

/// Cross-calibration of a dark frame against the frame one step lighter (MOV-158). Whether a ProRAW main frame and a
/// Bayer dark frame share one linear scale is a hypothesis until measured on device; the report's calibration error
/// is that check.
extension HighlightMeasurer {
    /// Lighter-frame pixels used, by brightest channel as a share of its clip: well exposed in both frames, clear of the
    /// clip's rolloff (engineering choice).
    static let calibrationRange = 0.25...0.8
    /// Fewer pixels than this in range keeps the nominal (Exif) stops: the median of a few noisy ratios is no better.
    static let minimumCalibrationPixels = 256
    /// The ratio's median is found within this many stops of the nominal; a frame further off keeps the nominal stops.
    static let calibrationSearchStops = 2.0
    /// Histogram resolution: a thousandth of a stop, well under the 0.02-stop tolerance.
    static let calibrationBinsPerStop = 1024.0

    /// The darker frame's stops under the main frame: the lighter frame's stops plus the median of log2(Y_lighter ÷
    /// Y_darker) over pixels in `calibrationRange` in the lighter frame and unsaturated in the darker one (Y the BT.709
    /// luminance; a histogram median, so outliers such as moving lights and noise do not pull it). The median of a ratio
    /// is that of its noisy denominator inverted, so shot noise does not bias it.
    static func calibratedStops(lighter: Exposure, darker: [Float], darkerClipLevel: Double, nominalStops: Double) -> (
        stops: Double, pixels: Int
    ) {
        let (low, high) = (Float(calibrationRange.lowerBound * lighter.clipLevel), Float(calibrationRange.upperBound * lighter.clipLevel))
        let darkerSaturation = Float(darkFrameSaturationShare * darkerClipLevel)
        let origin = nominalStops - calibrationSearchStops
        let bins = Int(2 * calibrationSearchStops * calibrationBinsPerStop)
        var histogram = [Int](repeating: 0, count: bins)
        var count = 0
        for pixel in stride(from: 0, to: min(lighter.pixels.count, darker.count), by: 4) {
            let brightest = brightest(lighter.pixels, pixel)
            guard brightest >= low, brightest <= high, self.brightest(darker, pixel) < darkerSaturation else { continue }
            let (yLighter, yDarker) = (luminance(lighter.pixels, pixel), luminance(darker, pixel))
            guard yLighter > 0, yDarker > 0 else { continue }
            let bin = Int(((lighter.stops + log2(yLighter / yDarker)) - origin) * calibrationBinsPerStop)
            guard (0..<bins).contains(bin) else { continue }
            histogram[bin] += 1
            count += 1
        }
        guard count >= minimumCalibrationPixels else { return (nominalStops, count) }
        let half = Double(count) / 2
        var below = 0
        for (bin, n) in histogram.enumerated() {
            if Double(below + n) >= half {
                // Linear within the bin, so the median resolves finer than a bin.
                return (origin + (Double(bin) + (half - Double(below)) / Double(n)) / calibrationBinsPerStop, count)
            }
            below += n
        }
        return (nominalStops, count)
    }

    /// BT.709 luminance of a working-space (linear sRGB) pixel.
    private static func luminance(_ pixels: [Float], _ pixel: Int) -> Double {
        let (kr, kb) = YCbCrMatrix.bt709.weights
        return kr * Double(pixels[pixel]) + (1 - kr - kb) * Double(pixels[pixel + 1]) + kb * Double(pixels[pixel + 2])
    }
}
