import EmulsionCore
import Foundation
import Observation

/// Originals and an index of their edits, in one folder. See Packages/EmulsionKit/NOTES.md, "PhotoStore".
@MainActor @Observable
public final class PhotoStore {
    public private(set) var photos: [PhotoRecord] = []
    /// A problem no caller could be told about directly; set it to nil once shown.
    public var lastError: EmulsionError?
    public let imports = ImportActivity()
    /// The photo open in the editor.
    private(set) var openPhoto: PhotoRecord.ID?
    /// Called when a photo is about to fill the editor or the library's preview.
    @ObservationIgnored var largePreviewWillRender: (() -> Void)?
    package nonisolated let folder: URL
    private let importer: OriginalImporter
    package let renderService: RenderService
    var indexURL: URL { folder.appending(path: StoredFileName.libraryIndex) }
    /// False while the index on disk couldn't be read or moved aside: never overwrite it.
    private var canWriteIndex = true
    /// So a full disk is reported once, not on every slider rest.
    private var hasReportedSaveFailure = false
    private var unsavedExposureAnchors: [UUID: StoredExposureAnchor] = [:]
    private var exposureAnchorSave: Task<Void, Never>?
    /// Callers waiting for the next anchor save; for tests, so they never wait on the clock.
    private var exposureAnchorSaveWaiters: [CheckedContinuation<Void, Never>] = []
    static let exposureAnchorSaveDelay = Duration.seconds(1)
    /// Highlight energy measurements in flight (MOV-158), by photo.
    var highlightMeasurements: [UUID: Task<Void, Never>] = [:]
    /// Photos whose gain map was looked for this launch, so opening one again doesn't measure it again.
    @ObservationIgnored var gainMapsLookedFor: Set<UUID> = []
    /// Photos opened while another measurement ran, measured next, in order.
    @ObservationIgnored var queuedGainMapMeasurements: [UUID] = []
    /// Awaited by every highlight measurement before it starts, so a test can hold one; nil (no wait) in the app.
    @ObservationIgnored var highlightMeasurementGate: (@Sendable () async -> Void)?

    public convenience init() {
        self.init(folder: StoredFileName.appFolderURL, renderService: .shared)
    }

    func open(_ photo: PhotoRecord) {
        prepareForLargePreview()
        openPhoto = photo.id
        renderService.open(url(for: photo))
    }

    /// Call before showing a photo large outside the editor: background work holding `RenderService` makes way.
    public func prepareForLargePreview() { largePreviewWillRender?() }

    func close(_ photo: PhotoRecord) {
        if openPhoto == photo.id { openPhoto = nil }
        renderService.close(url(for: photo))
    }

    init(folder: URL, renderService: RenderService, importer: OriginalImporter = OriginalImporter()) {
        self.importer = importer
        self.folder = folder
        self.renderService = renderService
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        removeUnfinishedImports()
        loadIndex()
        restoreExposureAnchors()
        restoreHighlightMaps()
        Task { [weak self, anchors = renderService.measuredExposureAnchors] in
            for await (file, anchor) in anchors { self?.keepExposureAnchor(anchor, for: file) }
        }
    }

    /// Copies an import was making when the app was closed. Its photos were never in the library.
    private func removeUnfinishedImports() {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []
        for name in names where name.hasPrefix(StoredFileName.importStagingPrefix) {
            try? FileManager.default.removeItem(at: folder.appending(path: name))
        }
    }

    private func loadIndex() {
        let saved: Data
        do {
            saved = try Data(contentsOf: indexURL)
        } catch CocoaError.fileReadNoSuchFile {
            let originals = originalFiles()
            if !originals.isEmpty { recoverOriginals(originals) }
            return
        } catch {
            canWriteIndex = false
            recoverOriginals(originalFiles())
            return
        }
        do {
            photos = existingPhotos(try JSONDecoder().decode([PhotoRecord].self, from: saved))
        } catch {
            keepCorruptIndex()
            let readable = (try? JSONDecoder().decode([RecoverablePhotoRecord].self, from: saved))?.compactMap(\.photo) ?? []
            recoverOriginals(originalFiles(), preserving: existingPhotos(readable))
        }
    }

    public func url(for photo: PhotoRecord) -> URL { folder.appending(path: photo.fileName) }
    public func photo(_ id: UUID) -> PhotoRecord? { photos.first { $0.id == id } }

    @discardableResult
    public func add(_ data: Data) async throws -> PhotoRecord {
        try await insert([.data(data, fileExtension: nil)])[0]
    }

    @discardableResult
    public func add(_ data: Data, fileExtension: String, look: Adjustments = Adjustments()) async throws -> PhotoRecord {
        try await insert([.data(data, fileExtension: fileExtension)], look: look)[0]
    }

    /// A photo from the in-app camera; its dark frames, if any, are measured in the background (MOV-158) and only the
    /// resulting map is stored. The photo is usable at once.
    @discardableResult
    public func add(_ photo: CapturedPhoto, look: Adjustments = Adjustments()) async throws -> PhotoRecord {
        let original = OriginalImporter.Original.data(photo.data, fileExtension: photo.fileExtension)
        let record = try await insert(
            [original], look: look, capture: photo.highlightReport, takenAt: photo.info.capturedAt)[0]
        if !photo.darkFrames.isEmpty { measureHighlights(of: record, darkFrames: photo.measurableDarkFrames) }
        return record
    }

    public func addSamples() async throws {
        try await insert(Self.sampleURLs.map { .file($0) })
    }

    public nonisolated static let sampleURLs: [URL] =
        (Bundle.module.urls(forResourcesWithExtension: sampleFileExtension, subdirectory: samplesFolder) ?? [])
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
    private nonisolated static let samplesFolder = "Samples"
    private nonisolated static let sampleFileExtension = "jpg"

    public func delete(_ ids: some Sequence<UUID>) async {
        let selected = Set(ids)
        let removed = photos.filter { selected.contains($0.id) }
        let files = removed.map { url(for: $0) }
        guard !files.isEmpty else { return }
        do { try commit { $0.removeAll { selected.contains($0.id) } } } catch {
            report(error)
            return
        }
        for file in files {
            do {
                try FileManager.default.removeItem(at: file)
            } catch CocoaError.fileNoSuchFile {
            } catch {
                report(.libraryDeleteFailed)
            }
        }
        for photo in removed { forgetHighlights(of: photo) }
        // Last: it waits behind renders, and the app can be closed meanwhile.
        for file in files { await renderService.forget(file) }
    }

    public func update(_ id: UUID, adjustments: Adjustments) {
        guard let i = photos.firstIndex(where: { $0.id == id }), photos[i].adjustments != adjustments else { return }
        do { try commit { $0[i].adjustments = adjustments } } catch { report(error) }
    }

    public func delete(_ id: UUID) async {
        await delete([id])
    }

    @discardableResult
    private func insert(
        _ originals: [OriginalImporter.Original], look: Adjustments = Adjustments(), capture: HighlightCaptureReport? = nil,
        takenAt: Date? = nil
    ) async throws -> [PhotoRecord] {
        guard canWriteIndex else { throw EmulsionError.librarySaveFailed }
        var added = try await importer.prepare(originals, in: folder)
        for index in added.indices {
            added[index].adjustments = .defaults(for: added[index].id, look: look)
            added[index].highlightCapture = capture
            // A capture can wait its turn to be saved (MOV-245).
            if let takenAt { added[index].created = takenAt }
        }
        do {
            try Task.checkCancellation()
            // No suspension until published, so an import can't undo a delete or an edit.
            try commit { $0.insert(contentsOf: added, at: 0) }
            if renderService.rendersMeasuredHighlights {
                for photo in added where !photo.isRAW { measureGainMapHighlights(of: photo) }
            }
            return added
        } catch {
            await importer.remove(added, from: folder)
            throw error
        }
    }

    func commit(_ change: (inout [PhotoRecord]) -> Void) throws(EmulsionError) {
        guard canWriteIndex else { throw .librarySaveFailed }
        var updated = photos
        change(&updated)
        do {
            try JSONEncoder().encode(updated).write(to: indexURL, options: .atomic)
        } catch {
            throw .librarySaveFailed
        }
        hasReportedSaveFailure = false
        photos = updated
    }

    private func restoreExposureAnchors() {
        for photo in photos {
            if let anchor = photo.exposureAnchor, anchor.isReliable { renderService.restoreExposureAnchor(anchor, for: url(for: photo)) }
        }
    }

    private func keepExposureAnchor(_ anchor: StoredExposureAnchor, for file: URL) {
        guard let photo = photos.first(where: { $0.fileName == file.lastPathComponent }) else { return }
        unsavedExposureAnchors[photo.id] = anchor
        guard exposureAnchorSave == nil else { return }
        saveExposureAnchors()
        exposureAnchorSave = Task {
            try? await Task.sleep(for: Self.exposureAnchorSaveDelay)
            exposureAnchorSave = nil
            if !unsavedExposureAnchors.isEmpty { saveExposureAnchors() }
        }
    }

    private func saveExposureAnchors() {
        let anchors = unsavedExposureAnchors
        unsavedExposureAnchors = [:]
        do {
            try commit { photos in
                for i in photos.indices {
                    if let anchor = anchors[photos[i].id] { photos[i].exposureAnchor = anchor }
                }
            }
        } catch {
            report(error)
        }
        let waiters = exposureAnchorSaveWaiters
        exposureAnchorSaveWaiters = []
        for waiter in waiters { waiter.resume() }
    }

    /// Returns after the next attempt to save measured anchors, whether it succeeded or not; for tests.
    func exposureAnchorsSaved() async {
        await withCheckedContinuation { exposureAnchorSaveWaiters.append($0) }
    }

    func report(_ error: EmulsionError) {
        if error == .librarySaveFailed {
            guard !hasReportedSaveFailure else { return }
            hasReportedSaveFailure = true
        }
        lastError = error
    }

    private func keepCorruptIndex() {
        do {
            try FileManager.default.setAside(indexURL, prefix: StoredFileName.unreadableLibraryIndexPrefix)
        } catch {
            canWriteIndex = false
        }
    }

    private func existingPhotos(_ records: [PhotoRecord]) -> [PhotoRecord] {
        records.filter { FileManager.default.fileExists(atPath: url(for: $0).path(percentEncoded: false)) }
    }

    private func originalFiles() -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])) ?? []
        return files.filter { UUID(uuidString: $0.deletingPathExtension().lastPathComponent) != nil }
    }

    private func recoverOriginals(_ originals: [URL], preserving readable: [PhotoRecord] = []) {
        lastError = .libraryUnreadable
        let saved = Dictionary(readable.map { ($0.fileName, $0) }, uniquingKeysWith: { first, _ in first })
        let recovered = originals.compactMap { file -> PhotoRecord? in
            guard let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent) else { return nil }
            if let record = saved[file.lastPathComponent] { return record }
            let created = (try? file.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            let isRAW = (try? Data(contentsOf: file, options: .mappedIfSafe)).map(Developer.isRAW) ?? false
            var record = PhotoRecord(
                id: id, created: created, captureDate: ExportMetadata(contentsOf: file, includingLocation: false).captureDate(),
                fileName: file.lastPathComponent, isRAW: isRAW, adjustments: .defaults(for: id))
            let map = StoredFileName.highlightMap(forOriginal: record.fileName)
            if FileManager.default.fileExists(atPath: folder.appending(path: map).path(percentEncoded: false)) {
                record.highlightMapFileName = map
            }
            return record
        }
        let newestFirst = recovered.sorted { $0.created > $1.created }
        do { try commit { $0 = newestFirst } } catch { photos = newestFirst }
    }
}

private struct RecoverablePhotoRecord: Decodable {
    let photo: PhotoRecord?

    init(from decoder: any Decoder) {
        photo = try? PhotoRecord(from: decoder)
    }
}
