import EmulsionCore
import Foundation

/// Photos taken with the Lock Screen camera. See Packages/EmulsionKit/NOTES.md, "Lock Screen capture".
extension PhotoStore {
    /// The Lock Screen camera's own library, inside the folder the system hands to the app afterwards.
    public convenience init(lockedCaptureSession session: URL) {
        self.init(folder: Self.lockedCaptureFolder(in: session), renderService: .shared)
    }

    nonisolated static func lockedCaptureFolder(in session: URL) -> URL {
        session.appending(path: StoredFileName.appFolder, directoryHint: .isDirectory)
    }

    /// Copies a Lock Screen session's photos into the library with their edits. True once the library has all of them,
    /// so the session can be deleted; otherwise the problem is in `lastError` and the session must be kept.
    public func importLockedCaptures(from session: URL) async -> Bool {
        let source = Self.lockedCaptureFolder(in: session)
        do {
            let captured = try await importer.lockedCaptures(in: source).filter { photo($0.id) == nil }
            guard !captured.isEmpty else { return true }
            guard canWriteIndex else { throw EmulsionError.librarySaveFailed }
            try await importer.copy(captured, from: source, to: folder)
            // No suspension until published, as in `insert`.
            do {
                try commit { photos in
                    for photo in captured where !photos.contains(where: { $0.id == photo.id }) {
                        let older = photos.firstIndex { $0.created <= photo.created } ?? photos.endIndex
                        photos.insert(photo, at: older)
                    }
                }
            } catch {
                await importer.remove(captured, from: folder)
                throw error
            }
            for photo in captured {
                if let anchor = photo.exposureAnchor { renderService.restoreExposureAnchor(anchor, for: url(for: photo)) }
            }
            return true
        } catch {
            report(error as? EmulsionError ?? .librarySaveFailed)
            return false
        }
    }
}

extension OriginalImporter {
    /// The session's records, and any original whose record wasn't written before the system ended the camera.
    fileprivate func lockedCaptures(in source: URL) throws -> [PhotoRecord] {
        let files: [URL]
        do {
            files = try FileManager.default.contentsOfDirectory(at: source, includingPropertiesForKeys: [.creationDateKey])
        } catch CocoaError.fileReadNoSuchFile {
            return []
        }
        let index = try? Data(contentsOf: source.appending(path: StoredFileName.libraryIndex))
        let records = index.flatMap { try? JSONDecoder().decode([RecoverablePhotoRecord].self, from: $0) }?.compactMap(\.photo) ?? []
        let saved = Dictionary(records.map { ($0.fileName, $0) }, uniquingKeysWith: { first, _ in first })
        return files.compactMap { saved[$0.lastPathComponent] ?? PhotoRecord(recovering: $0) }
    }

    /// A copy left by an interrupted import is replaced.
    fileprivate func copy(_ records: [PhotoRecord], from source: URL, to folder: URL) throws {
        var copied: [PhotoRecord] = []
        do {
            for record in records {
                try Task.checkCancellation()
                let destination = folder.appending(path: record.fileName)
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.copyItem(at: source.appending(path: record.fileName), to: destination)
                copied.append(record)
            }
        } catch {
            remove(copied, from: folder)
            throw error
        }
    }
}
