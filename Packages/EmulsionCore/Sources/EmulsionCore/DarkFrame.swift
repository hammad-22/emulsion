import Foundation
import ImageIO

/// A RAW frame captured darker than the main one right after it, to measure the light the main frame clipped (MOV-158).
public struct DarkFrame: Sendable {
    public let data: Data
    /// Nominal stops darker than the main frame, from Exif (`exposureStops(mainMetadata:darkMetadata:)`).
    public let exposureStops: Double

    public init(data: Data, exposureStops: Double) {
        self.data = data
        self.exposureStops = exposureStops
    }

    /// log2((t·ISO/N²)_main ÷ (t·ISO/N²)_dark) from each frame's Exif exposure time t, ISO and f-number N (the aperture
    /// can differ between frames on a variable-aperture lens). Each dictionary is an image's properties (with an Exif
    /// dictionary) or the Exif dictionary itself; nil when a value is missing or not positive.
    public static func exposureStops(mainMetadata: [String: Any], darkMetadata: [String: Any]) -> Double? {
        guard let main = exposure(mainMetadata), let dark = exposure(darkMetadata) else { return nil }
        return log2(main / dark)
    }

    /// The Exif exposure time (seconds), ISO and f-number of an image's properties (with an Exif dictionary) or of the
    /// Exif dictionary itself; each nil when missing.
    public static func exifExposure(_ metadata: [String: Any]) -> (seconds: Double?, iso: Double?, fNumber: Double?) {
        let exif = metadata[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? metadata
        func number(_ key: CFString) -> Double? {
            let value = exif[key as String]
            return ((value as? [NSNumber])?.first ?? value as? NSNumber).map(\.doubleValue)
        }
        return (number(kCGImagePropertyExifExposureTime), number(kCGImagePropertyExifISOSpeedRatings), number(kCGImagePropertyExifFNumber))
    }

    /// t·ISO/N², proportional to the light each pixel collects per unit of scene luminance, in sensor units.
    private static func exposure(_ metadata: [String: Any]) -> Double? {
        let exposure = exifExposure(metadata)
        guard let time = exposure.seconds, let iso = exposure.iso, let fNumber = exposure.fNumber, time > 0, iso > 0, fNumber > 0
        else { return nil }
        return time * iso / (fNumber * fNumber)
    }
}
