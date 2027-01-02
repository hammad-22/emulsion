import EmulsionCore
import Foundation

public struct PhotoRecord: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    /// When the photo was taken with the app, or joined the library.
    public internal(set) var created: Date
    /// From the file's Exif; nil when it has none, and in libraries from before this was stored.
    var captureDate: CaptureDate?
    public let fileName: String
    public let isRAW: Bool
    public var adjustments: Adjustments
    /// RAW only, saved after the first develop.
    var exposureAnchor: StoredExposureAnchor?
    /// The stored highlight energy map beside the original (MOV-158), once measured.
    public internal(set) var highlightMapFileName: String?
    /// How the map was measured.
    public internal(set) var highlightMeasurement: HighlightMeasurementReport?
    /// How the in-app camera took the dark frames, when it was asked to.
    public internal(set) var highlightCapture: HighlightCaptureReport?
    /// Why measuring failed or found nothing to measure, when it was tried and gave no map.
    public internal(set) var highlightMeasurementFailure: String?

    /// When the photo was taken, by the clock there, or when it joined the library if that isn't known.
    public func dateTaken(_ format: Date.FormatStyle) -> String {
        guard let captureDate else { return created.formatted(format) }
        var format = format
        format.timeZone = captureDate.timeZone
        return captureDate.date.formatted(format)
    }

    public var isEdited: Bool { adjustments != adjustments.defaultLookKeepingTheSeed }
}

extension PhotoRecord {
    /// Only the ID and file name are required (MOV-128).
    public init(from decoder: any Decoder) throws {
        let saved = try decoder.container(keyedBy: CodingKeys.self)
        id = try saved.decode(UUID.self, forKey: .id)
        fileName = try saved.decode(String.self, forKey: .fileName)
        created = try saved.decodeIfPresent(Date.self, forKey: .created) ?? .distantPast
        captureDate = try? saved.decodeIfPresent(CaptureDate.self, forKey: .captureDate)
        isRAW = try saved.decodeIfPresent(Bool.self, forKey: .isRAW) ?? false
        adjustments = try saved.decodeIfPresent(Adjustments.self, forKey: .adjustments) ?? .defaults(for: id)
        // A cache: one that doesn't decode is measured again.
        exposureAnchor = try? saved.decodeIfPresent(StoredExposureAnchor.self, forKey: .exposureAnchor)
        // Diagnostics and a cache of a file beside the original: an unreadable value is dropped, never the record.
        highlightMapFileName = try? saved.decodeIfPresent(String.self, forKey: .highlightMapFileName)
        highlightMeasurement = try? saved.decodeIfPresent(HighlightMeasurementReport.self, forKey: .highlightMeasurement)
        highlightCapture = try? saved.decodeIfPresent(HighlightCaptureReport.self, forKey: .highlightCapture)
        highlightMeasurementFailure = try? saved.decodeIfPresent(String.self, forKey: .highlightMeasurementFailure)
    }
}
