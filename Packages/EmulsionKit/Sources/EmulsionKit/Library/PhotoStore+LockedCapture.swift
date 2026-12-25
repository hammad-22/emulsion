import EmulsionCore
import Foundation

/// Photos taken with the Lock Screen camera. See Packages/EmulsionKit/NOTES.md, "Lock Screen capture".
extension PhotoStore {
    /// The Lock Screen camera's own library, in the folder the system hands to the app afterwards.
    public convenience init(lockedCaptureSession session: URL) {
        self.init(folder: session, renderService: .shared)
    }

    /// Copies a Lock Screen session's photos into the library with their edits. True once the library has all of them,
    /// so the session can be deleted; otherwise it must be kept, and any problem is in `lastError`.
    public func importLockedCaptures(from session: URL) async -> Bool {
        guard lockedCaptureImports.insert(session).inserted else { return false }
        defer { lockedCaptureImports.remove(session) }
        do {
            let captured = try await importer.lockedCaptures(in: session).filter { photo($0.id) == nil }
            guard !captured.isEmpty else { return true }
            do {
                try await importer.copy(captured, from: session, to: folder)
                // No suspension until published, as in `insert`.
                try commit { photos in
                    for photo in captured {
                        let older = photos.firstIndex { $0.created <= photo.created } ?? photos.endIndex
                        photos.insert(photo, at: older)
                    }
                }
            } catch {
                await importer.remove(captured, from: folder)
                throw error
            }
            restoreExposureAnchors(of: captured)
            return true
        } catch {
            report(error as? EmulsionError ?? .librarySaveFailed)
            return false
        }
    }
}

extension OriginalImporter {
    /// The session's records, and any original whose record wasn't written before the system ended the camera.
    fileprivate func lockedCaptures(in session: URL) throws -> [PhotoRecord] {
        let files: [URL]
        do {
            files = try FileManager.default.contentsOfDirectory(at: session, includingPropertiesForKeys: [.creationDateKey])
        } catch CocoaError.fileReadNoSuchFile {
            return []
        }
        let index = try? Data(contentsOf: session.appending(path: StoredFileName.libraryIndex))
        return PhotoRecord.records(for: files, saved: index.map(PhotoRecord.readable) ?? [])
    }

    /// A copy left by an interrupted import is replaced.
    fileprivate func copy(_ records: [PhotoRecord], from session: URL, to folder: URL) throws {
        for record in records {
            try Task.checkCancellation()
            let destination = folder.appending(path: record.fileName)
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.copyItem(at: session.appending(path: record.fileName), to: destination)
        }
    }
}
