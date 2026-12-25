import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The capture metadata an export keeps: date, camera and exposure (MOV-91), and the location only on request
/// (MOV-126). Orientation is left out because the develop already turned the pixels upright.
public struct ExportMetadata {
    /// EXIF capture date, exposure and lens keys; excludes `ColorSpace` (the export's own) and `UserComment` (the lab's `comment`).
    private static let allowedExifKeys: Set<String> = [
        kCGImagePropertyExifDateTimeOriginal as String,
        kCGImagePropertyExifDateTimeDigitized as String,
        kCGImagePropertyExifOffsetTime as String,
        kCGImagePropertyExifOffsetTimeOriginal as String,
        kCGImagePropertyExifOffsetTimeDigitized as String,
        kCGImagePropertyExifSubsecTime as String,
        kCGImagePropertyExifSubsecTimeOriginal as String,
        kCGImagePropertyExifSubsecTimeDigitized as String,
        kCGImagePropertyExifExposureTime as String,
        kCGImagePropertyExifFNumber as String,
        kCGImagePropertyExifISOSpeedRatings as String,
        kCGImagePropertyExifFocalLength as String,
        kCGImagePropertyExifFocalLenIn35mmFilm as String,
        kCGImagePropertyExifLensMake as String,
        kCGImagePropertyExifLensModel as String,
        kCGImagePropertyExifLensSpecification as String,
        kCGImagePropertyExifExposureBiasValue as String,
        kCGImagePropertyExifWhiteBalance as String,
        kCGImagePropertyExifFlash as String,
        kCGImagePropertyExifMeteringMode as String,
        kCGImagePropertyExifExposureProgram as String,
        kCGImagePropertyExifBrightnessValue as String,
        kCGImagePropertyExifShutterSpeedValue as String,
        kCGImagePropertyExifApertureValue as String,
    ]

    /// Camera TIFF keys; excludes `Orientation` because `Developer` already rotates exported pixels upright.
    private static let allowedTIFFKeys: Set<String> = [
        kCGImagePropertyTIFFMake as String,
        kCGImagePropertyTIFFModel as String,
        kCGImagePropertyTIFFDateTime as String,
    ]

    /// GPS keys copied only when the user opts in (`includingLocation`).
    private static let allowedGPSKeys: Set<String> = [
        kCGImagePropertyGPSLatitude as String,
        kCGImagePropertyGPSLatitudeRef as String,
        kCGImagePropertyGPSLongitude as String,
        kCGImagePropertyGPSLongitudeRef as String,
        kCGImagePropertyGPSAltitude as String,
        kCGImagePropertyGPSAltitudeRef as String,
        kCGImagePropertyGPSTimeStamp as String,
        kCGImagePropertyGPSDateStamp as String,
        kCGImagePropertyGPSImgDirection as String,
        kCGImagePropertyGPSImgDirectionRef as String,
        kCGImagePropertyGPSHPositioningError as String,
        kCGImagePropertyGPSSpeed as String,
        kCGImagePropertyGPSSpeedRef as String,
    ]

    /// ImageIO properties, one dictionary per kind (Exif, TIFF, GPS).
    let imageProperties: [String: Any]

    /// Nothing from the source.
    public static var empty: ExportMetadata { ExportMetadata(imageProperties: [:]) }

    /// Reads the file's header, not its pixels; empty when the file has none or can't be read.
    public init(contentsOf url: URL, includingLocation: Bool) {
        var (type, properties) = Self.header(of: url)
        // Measured (macOS 27.2): ImageIO's RAW reader leaves out the capture time's UTC offset. Its TIFF reader has it,
        // but reads only RAW files that start with a preview image, as ProRAW does; others export without the offset.
        if type?.conforms(to: .rawImage) == true {
            let exif = kCGImagePropertyExifDictionary as String
            let asTIFF = Self.header(of: url, hint: .tiff).properties[exif] as? [String: Any] ?? [:]
            properties[exif] = (properties[exif] as? [String: Any] ?? [:]).merging(asTIFF) { fromRAW, _ in fromRAW }
        }
        self.init(sourceProperties: properties, includingLocation: includingLocation)
    }

    private static func header(of url: URL, hint: UTType? = nil) -> (type: UTType?, properties: [String: Any]) {
        let options = hint.map { [kCGImageSourceTypeIdentifierHint: $0.identifier] as CFDictionary }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options) else { return (nil, [:]) }
        let type = (CGImageSourceGetType(source) as String?).flatMap { UTType($0) }
        // The primary image is the one Core Image develops; in a HEIC it needn't be the first.
        let primary = CGImageSourceGetPrimaryImageIndex(source)
        return (type, CGImageSourceCopyPropertiesAtIndex(source, primary, nil) as? [String: Any] ?? [:])
    }

    init(sourceProperties: [String: Any], includingLocation: Bool) {
        var allowed = [
            kCGImagePropertyExifDictionary as String: Self.allowedExifKeys,
            kCGImagePropertyTIFFDictionary as String: Self.allowedTIFFKeys,
        ]
        if includingLocation { allowed[kCGImagePropertyGPSDictionary as String] = Self.allowedGPSKeys }

        var kept: [String: Any] = [:]
        for (dictionary, keys) in allowed {
            let values = (sourceProperties[dictionary] as? [String: Any])?.filter { keys.contains($0.key) } ?? [:]
            if !values.isEmpty { kept[dictionary] = values }
        }
        self.init(imageProperties: kept)
    }

    private init(imageProperties: [String: Any]) {
        self.imageProperties = imageProperties
    }

    func adding(comment: String?, exifColorSpace: Int?) -> [String: Any] {
        var properties = imageProperties
        var exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
        if let comment { exif[kCGImagePropertyExifUserComment as String] = comment }
        if let exifColorSpace { exif[kCGImagePropertyExifColorSpace as String] = exifColorSpace }
        guard !exif.isEmpty else { return properties }
        properties[kCGImagePropertyExifDictionary as String] = exif
        return properties
    }
}
