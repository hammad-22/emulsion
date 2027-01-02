import EmulsionCore
import Foundation

/// A library selection, in library order. Only file URLs survive from one export to the next.
public enum PhotoBatch: Sendable {
    case save, share
    case apply(Recipe)

    public struct Summary: Sendable {
        public fileprivate(set) var undo: Undo?
        public fileprivate(set) var succeeded = 0
        public fileprivate(set) var failed = 0
        public fileprivate(set) var files: [URL] = []
        public fileprivate(set) var errorToReport: (any Error)?
    }

    public struct Undo: Sendable {
        fileprivate let recipe: Recipe
        fileprivate var originals: [PhotoRecord.ID: Adjustments] = [:]

        /// A later edit or deletion takes precedence over this summary.
        @MainActor public func restore(in store: PhotoStore) throws(EmulsionError) {
            try store.commit { records in
                for index in records.indices {
                    guard let original = originals[records[index].id],
                        records[index].adjustments == recipe.applying(to: original)
                    else { continue }
                    records[index].adjustments = original
                }
            }
        }
    }

    @MainActor
    public func run(
        on ids: Set<PhotoRecord.ID>, in store: PhotoStore, settings: AppSettings, progress: (Int) -> Void
    ) async -> Summary {
        await run(on: ids, in: store, settings: settings, progress: progress, authorize: PhotoLibrarySaver.requestAccess) {
            try await PhotoLibrarySaver.save($0)
        }
    }

    @MainActor
    func run(
        on ids: Set<PhotoRecord.ID>, in store: PhotoStore, settings: AppSettings, progress: (Int) -> Void,
        authorize: () async throws -> Void, save: (Data) async throws -> Void
    ) async -> Summary {
        guard !ids.isEmpty, !Task.isCancelled else { return Summary() }
        let photos = store.photos.filter { ids.contains($0.id) }
        let format = settings.format
        let includeLocation = settings.includeLocationOnExport
        var summary = Summary(failed: ids.count - photos.count)
        do {
            switch self {
            case .save: try await authorize()
            case .share: break
            case .apply(let recipe):
                // One atomic index replacement, even for a whole roll. Read current edits at commit.
                await Task.yield()
                guard !Task.isCancelled else { return summary }
                var undo = Undo(recipe: recipe)
                try store.commit { records in
                    for index in records.indices where ids.contains(records[index].id) {
                        summary.succeeded += 1
                        let original = records[index].adjustments
                        let applied = recipe.applying(to: original)
                        guard original != applied else { continue }
                        undo.originals[records[index].id] = original
                        records[index].adjustments = applied
                    }
                }
                if !undo.originals.isEmpty { summary.undo = undo }
                summary.failed = ids.count - summary.succeeded
                progress(ids.count)
                return summary
            }
        } catch {
            return Summary(failed: ids.count, errorToReport: error)
        }

        for (index, photo) in photos.enumerated() {
            if Task.isCancelled { break }
            do {
                let data = try await store.renderService.export(
                    store.url(for: photo), photo.adjustments, format: format, includeLocation: includeLocation)
                try Task.checkCancellation()
                if case .share = self {
                    // Captures in the same second otherwise have the same name at the destination.
                    let name = PhotoExport.fileName(of: photo, exportedAs: data, format: format)
                    summary.files.append(try await ExportFolder.write(data, named: "\(index + 1) \(name)"))
                } else {
                    try await save(data)
                }
                summary.succeeded += 1
            } catch {
                if Task.isCancelled && error is CancellationError { break }
                summary.failed += 1
                if summary.errorToReport == nil || error.isPhotosAccessDenied { summary.errorToReport = error }
                if error.isPhotosAccessDenied {
                    summary.failed = ids.count - summary.succeeded
                    break
                }
            }
            progress(summary.succeeded + summary.failed)
        }
        return summary
    }
}
