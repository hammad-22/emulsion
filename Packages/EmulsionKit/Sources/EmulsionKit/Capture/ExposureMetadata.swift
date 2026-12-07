import EmulsionCore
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
        // The Exif reader dark frames are measured with (MOV-158), so both read a photo's exposure alike.
        let exposure = DarkFrame.exifExposure(metadata)
        let exif = metadata[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
        self.init(
            exposureSeconds: exposure.seconds, iso: exposure.iso, aperture: exposure.fNumber,
            focalLengthMillimetres: (exif[kCGImagePropertyExifFocalLength as String] as? NSNumber)?.doubleValue)
    }
}
