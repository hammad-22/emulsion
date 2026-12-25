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
            let alreadyImported = Set(importedLockedCaptures()[session.lastPathComponent] ?? [])
            let captured = try await importer.lockedCaptures(in: session).filter {
                photo($0.id) == nil && !alreadyImported.contains($0.id)
            }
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
            keepImportedLockedCaptures { $0[session.lastPathComponent] = Array(alreadyImported.union(captured.map(\.id))) }
            return true
        } catch is CancellationError {
            return false
        } catch {
            report(error as? EmulsionError ?? .librarySaveFailed)
            return false
        }
    }

    /// Call once the session's folder is deleted.
    public func forgetLockedCaptures(from session: URL) {
        keepImportedLockedCaptures { $0[session.lastPathComponent] = nil }
    }

    private var importedLockedCapturesURL: URL { folder.appending(path: StoredFileName.importedLockedCaptures) }

    /// Photo IDs by session, so a session the system offers again doesn't bring back a photo deleted since.
    private func importedLockedCaptures() -> [String: [UUID]] {
        guard let saved = try? Data(contentsOf: importedLockedCapturesURL) else { return [:] }
        return (try? JSONDecoder().decode([String: [UUID]].self, from: saved)) ?? [:]
    }

    private func keepImportedLockedCaptures(_ change: (inout [String: [UUID]]) -> Void) {
        let saved = importedLockedCaptures()
        var updated = saved
        change(&updated)
        guard updated != saved else { return }
        try? JSONEncoder().encode(updated).write(to: importedLockedCapturesURL, options: .atomic)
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
        let saved: [PhotoRecord]
        do {
            saved = PhotoRecord.readable(in: try Data(contentsOf: session.appending(path: StoredFileName.libraryIndex)))
        } catch CocoaError.fileReadNoSuchFile {
            saved = []
        }
        return PhotoRecord.records(for: files, saved: saved)
    }

    /// A copy left by an interrupted import is replaced.
    fileprivate func copy(_ records: [PhotoRecord], from session: URL, to folder: URL) throws {
        let staging = try makeStagingFolder(in: folder)
        defer { try? FileManager.default.removeItem(at: staging) }
        for record in records {
            try Task.checkCancellation()
            try FileManager.default.copyItem(
                at: session.appending(path: record.fileName), to: staging.appending(path: record.fileName))
        }
        for record in records {
            let destination = folder.appending(path: record.fileName)
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: staging.appending(path: record.fileName), to: destination)
        }
    }
}
