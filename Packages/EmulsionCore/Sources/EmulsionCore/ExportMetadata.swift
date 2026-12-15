import Foundation
import ImageIO

/// Whitelisted capture metadata preserved on export (MOV-91).
///
/// Carries capture date and camera EXIF/TIFF fields from the source file while keeping exported pixels upright
/// (no stale TIFF orientation) and keeping GPS location opt-in (`includeLocation`, off by default per MOV-126).
public struct ExportMetadata: Sendable, Equatable {
    enum Value: Sendable, Equatable {
        case string(String)
        case bool(Bool)
        case int(Int)
        case double(Double)
        case array([Value])

        init?(propertyList value: Any) {
            if let text = value as? String {
                self = .string(text)
            } else if let number = value as? NSNumber {
                if CFGetTypeID(number) == CFBooleanGetTypeID() {
                    self = .bool(number.boolValue)
                } else if CFNumberIsFloatType(number) {
                    let doubleValue = number.doubleValue
                    guard doubleValue.isFinite else { return nil }
                    self = .double(doubleValue)
                } else {
                    self = .int(number.intValue)
                }
            } else if let elements = value as? [Any] {
                let converted = elements.compactMap(Value.init(propertyList:))
                guard converted.count == elements.count else { return nil }
                self = .array(converted)
            } else {
                return nil
            }
        }

        var propertyList: Any {
            switch self {
            case .string(let text): text
            case .bool(let flag): flag
            case .int(let number): number
            case .double(let number): number
            case .array(let elements): elements.map(\.propertyList)
            }
        }
    }

    /// EXIF capture date, exposure and lens keys; excludes `ColorSpace` (MOV-129) and `UserComment` (owned by `comment`).
    private static let allowedExifKeys: [String] = [
        kCGImagePropertyExifDateTimeOriginal,
        kCGImagePropertyExifDateTimeDigitized,
        kCGImagePropertyExifOffsetTime,
        kCGImagePropertyExifOffsetTimeOriginal,
        kCGImagePropertyExifOffsetTimeDigitized,
        kCGImagePropertyExifSubsecTime,
        kCGImagePropertyExifSubsecTimeOriginal,
        kCGImagePropertyExifSubsecTimeDigitized,
        kCGImagePropertyExifExposureTime,
        kCGImagePropertyExifFNumber,
        kCGImagePropertyExifISOSpeedRatings,
        kCGImagePropertyExifFocalLength,
        kCGImagePropertyExifFocalLenIn35mmFilm,
        kCGImagePropertyExifLensMake,
        kCGImagePropertyExifLensModel,
        kCGImagePropertyExifLensSpecification,
        kCGImagePropertyExifExposureBiasValue,
        kCGImagePropertyExifWhiteBalance,
        kCGImagePropertyExifFlash,
        kCGImagePropertyExifMeteringMode,
        kCGImagePropertyExifExposureProgram,
        kCGImagePropertyExifBrightnessValue,
        kCGImagePropertyExifShutterSpeedValue,
        kCGImagePropertyExifApertureValue,
    ].map { $0 as String }

    /// Camera TIFF keys; excludes `Orientation` because `Developer` already rotates exported pixels upright.
    private static let allowedTIFFKeys: [String] = [
        kCGImagePropertyTIFFMake,
        kCGImagePropertyTIFFModel,
        kCGImagePropertyTIFFDateTime,
    ].map { $0 as String }

    /// GPS keys copied only when the user opts in (`includeLocation == true`).
    private static let allowedGPSKeys: [String] = [
        kCGImagePropertyGPSLatitude,
        kCGImagePropertyGPSLatitudeRef,
        kCGImagePropertyGPSLongitude,
        kCGImagePropertyGPSLongitudeRef,
        kCGImagePropertyGPSAltitude,
        kCGImagePropertyGPSAltitudeRef,
        kCGImagePropertyGPSTimeStamp,
        kCGImagePropertyGPSDateStamp,
        kCGImagePropertyGPSImgDirection,
        kCGImagePropertyGPSImgDirectionRef,
        kCGImagePropertyGPSHPositioningError,
        kCGImagePropertyGPSSpeed,
        kCGImagePropertyGPSSpeedRef,
    ].map { $0 as String }

    public static let empty = ExportMetadata(exif: [:], tiff: [:], gps: [:])

    let exif: [String: Value]
    let tiff: [String: Value]
    let gps: [String: Value]

    init(exif: [String: Value], tiff: [String: Value], gps: [String: Value]) {
        self.exif = exif
        self.tiff = tiff
        self.gps = gps
    }

    /// Reads whitelisted capture metadata from an image file on disk (header-only; works for RAW DNG, HEIC, JPEG).
    public init(contentsOf url: URL) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [AnyHashable: Any]
        else {
            self = .empty
            return
        }
        self.init(imageProperties: properties)
    }

    /// Reads whitelisted capture metadata from in-memory image bytes.
    public init(data: Data) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [AnyHashable: Any]
        else {
            self = .empty
            return
        }
        self.init(imageProperties: properties)
    }

    /// Extracts whitelisted capture metadata from an ImageIO / `CIImage.properties` dictionary.
    init(imageProperties properties: [AnyHashable: Any]) {
        self.exif = Self.filter(
            properties[kCGImagePropertyExifDictionary as String] ?? properties[kCGImagePropertyExifDictionary],
            allowed: Self.allowedExifKeys)
        self.tiff = Self.filter(
            properties[kCGImagePropertyTIFFDictionary as String] ?? properties[kCGImagePropertyTIFFDictionary],
            allowed: Self.allowedTIFFKeys)
        self.gps = Self.filter(
            properties[kCGImagePropertyGPSDictionary as String] ?? properties[kCGImagePropertyGPSDictionary],
            allowed: Self.allowedGPSKeys)
    }

    /// Builds the ImageIO properties dictionary for `CIImage.settingProperties(_:)`.
    func imageProperties(comment: String?, includeLocation: Bool) -> [AnyHashable: Any] {
        var result: [AnyHashable: Any] = [:]
        var exifDict = exif.mapValues(\.propertyList)
        if let comment {
            exifDict[kCGImagePropertyExifUserComment as String] = comment
        }
        if !exifDict.isEmpty {
            result[kCGImagePropertyExifDictionary as String] = exifDict
        }
        if !tiff.isEmpty {
            result[kCGImagePropertyTIFFDictionary as String] = tiff.mapValues(\.propertyList)
        }
        if includeLocation, !gps.isEmpty {
            result[kCGImagePropertyGPSDictionary as String] = gps.mapValues(\.propertyList)
        }
        return result
    }

    private static func filter(_ raw: Any?, allowed: [String]) -> [String: Value] {
        guard let dictionary = raw as? [AnyHashable: Any] else { return [:] }
        var kept: [String: Value] = [:]
        for name in allowed {
            if let value = dictionary[name] ?? dictionary[name as CFString], let converted = Value(propertyList: value) {
                kept[name] = converted
            }
        }
        return kept
    }
}
