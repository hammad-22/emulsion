import EmulsionCore
import Foundation
import ImageIO

/// A captured frame's exposure as the camera reported it in its Exif metadata, and when it was taken.
public struct CapturedExposure: Codable, Equatable, Sendable {
    public let exposureSeconds: Double?
    public let iso: Double?
    public let fNumber: Double?
    /// On the capture clock (`AVCapturePhoto.timestamp`), in seconds; nil when unknown.
    public let timestampSeconds: Double?

    init(exposureSeconds: Double?, iso: Double?, fNumber: Double?, timestampSeconds: Double?) {
        self.exposureSeconds = exposureSeconds
        self.iso = iso
        self.fNumber = fNumber
        self.timestampSeconds = timestampSeconds
    }

    /// From a photo's metadata (with an Exif dictionary, as `AVCapturePhoto.metadata`) or the Exif dictionary itself.
    init(metadata: [String: Any], timestampSeconds: Double?) {
        let exposure = DarkFrame.exifExposure(metadata)
        self.init(exposureSeconds: exposure.seconds, iso: exposure.iso, fNumber: exposure.fNumber, timestampSeconds: timestampSeconds)
    }

    /// The Exif dictionary `DarkFrame.exposureStops` reads.
    var exif: [String: Any] {
        var exif: [String: Any] = [:]
        if let exposureSeconds { exif[kCGImagePropertyExifExposureTime as String] = exposureSeconds }
        if let iso { exif[kCGImagePropertyExifISOSpeedRatings as String] = [iso] }
        if let fNumber { exif[kCGImagePropertyExifFNumber as String] = fNumber }
        return exif
    }

    /// Stops darker than `main` from both frames' Exif (`DarkFrame.exposureStops`); nil when a value is missing.
    func stops(darkerThan main: CapturedExposure) -> Double? {
        DarkFrame.exposureStops(mainMetadata: main.exif, darkMetadata: exif)
    }

    func milliseconds(after main: CapturedExposure?) -> Double? {
        guard let start = main?.timestampSeconds, let timestampSeconds else { return nil }
        return (timestampSeconds - start) * 1000
    }
}
