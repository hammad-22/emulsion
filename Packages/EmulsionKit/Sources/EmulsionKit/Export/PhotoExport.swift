import CoreTransferable
import EmulsionCore
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The open photo as a full-resolution file for the share sheet (Save to Files, AirDrop and other apps), developed with
/// the edit as it is when the file is asked for. See Packages/EmulsionKit/NOTES.md, "PhotoExport".
public struct PhotoExport: Transferable {
    private let session: EditSession
    private let format: Renderer.ExportFormat
    private let includeLocation: Bool

    public init(session: EditSession, format: Renderer.ExportFormat, includeLocation: Bool) {
        self.session = session
        self.format = format
        self.includeLocation = includeLocation
    }

    public static var transferRepresentation: some TransferRepresentation {
        file(.heic)
        file(.jpeg)
    }

    private static func file(_ format: Renderer.ExportFormat) -> some TransferRepresentation<PhotoExport> {
        FileRepresentation(exportedContentType: format.contentType) { export in
            SentTransferredFile(try await export.write())
        }
        .exportingCondition { $0.format == format }
    }

    func write() async throws -> URL {
        let data = try await session.exportData(format: format, includeLocation: includeLocation)
        return try await ExportFolder.write(data, named: Self.fileName(of: session.photo, exportedAs: data, format: format))
    }

    /// Dated by the file's own capture time, else by when Emulsion took or imported the photo.
    static func fileName(
        of photo: PhotoRecord, exportedAs data: Data, format: Renderer.ExportFormat, timeZone: TimeZone = .current
    ) -> String {
        let taken = captureTime(in: data) ?? added(photo, timeZone)
        return "Emulsion \(taken).\(format.contentType.preferredFilenameExtension ?? format.rawValue)"
    }

    /// EXIF's "2026:12:01 09:15:00", the clock where the photo was taken, as "2026-12-01 09.15.00".
    private static func captureTime(in data: Data) -> String? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any],
            let original = exif[kCGImagePropertyExifDateTimeOriginal] as? String,
            let parts = original.wholeMatch(of: /(\d{4}):(\d\d):(\d\d) (\d\d):(\d\d):(\d\d)/)?.output
        else { return nil }
        return "\(parts.1)-\(parts.2)-\(parts.3) \(parts.4).\(parts.5).\(parts.6)"
    }

    private static func added(_ photo: PhotoRecord, _ timeZone: TimeZone) -> String {
        photo.created.formatted(
            Date.VerbatimFormatStyle(
                format:
                    "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)",
                timeZone: timeZone, calendar: Calendar(identifier: .gregorian)))
    }
}
