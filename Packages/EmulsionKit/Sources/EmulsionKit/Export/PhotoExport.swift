import CoreTransferable
import EmulsionCore
import Foundation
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
        return try await ExportFolder.write(data, named: Self.fileName(of: session.photo, format: format))
    }

    static func fileName(of photo: PhotoRecord, format: Renderer.ExportFormat, timeZone: TimeZone = .current) -> String {
        let taken = photo.created.formatted(
            Date.VerbatimFormatStyle(
                format:
                    "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)",
                timeZone: timeZone, calendar: Calendar(identifier: .gregorian)))
        return "Emulsion \(taken).\(format.contentType.preferredFilenameExtension ?? format.rawValue)"
    }
}
