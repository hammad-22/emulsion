import Foundation
import ImageIO

/// The exposure a camera recorded, read from a photo's Exif dictionary.
struct ExposureMetadata: Equatable, Sendable {
    var exposureSeconds: Double?
    var iso: Double?
    var aperture: Double?
    var focalLengthMillimetres: Double?

    init(exposureSeconds: Double? = nil, iso: Double? = nil, aperture: Double? = nil, focalLengthMillimetres: Double? = nil) {
        self.exposureSeconds = exposureSeconds
        self.iso = iso
        self.aperture = aperture
        self.focalLengthMillimetres = focalLengthMillimetres
    }

    /// `metadata` as `AVCapturePhoto.metadata` or `CGImageSourceCopyPropertiesAtIndex` return it.
    init(metadata: [String: Any]) {
        let exif = metadata[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
        func number(_ key: CFString) -> Double? { (exif[key as String] as? NSNumber)?.doubleValue }
        exposureSeconds = number(kCGImagePropertyExifExposureTime)
        iso = (exif[kCGImagePropertyExifISOSpeedRatings as String] as? [NSNumber])?.first?.doubleValue
        aperture = number(kCGImagePropertyExifFNumber)
        focalLengthMillimetres = number(kCGImagePropertyExifFocalLength)
    }
}
