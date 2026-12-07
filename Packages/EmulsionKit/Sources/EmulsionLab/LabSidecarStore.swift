import EmulsionCore
import EmulsionKit
import Foundation
import Observation
import Synchronization

/// The lab's data per photo (MOV-179), in its own file beside the library index, which it never touches. A missing
/// file starts empty; a corrupt one is moved aside once and the lab starts empty. A file that can't be read, or a corrupt
/// one that can't be moved aside, is kept: the lab starts empty, says why in `lastError` and never writes over it, as
/// `PhotoStore` keeps its index. Debounced writes are encoded and
/// written off the main actor, atomic and in order; `flush()` encodes and writes on the caller, and may briefly wait
/// for a write already under way.
@MainActor @Observable
public final class LabSidecarStore {
    public private(set) var photos: [PhotoRecord.ID: LabPhotoData] = [:]
    /// Why the sidecar couldn't be read or the last write failed; nil once a write succeeds.
    public private(set) var lastError: String?
    /// The reason writes are off: the file on disk was never read and must not be replaced.
    @ObservationIgnored private var keptFileError: String?
    var fileURL: URL { writer.fileURL }
    private let writer: Writer
    private let saveDelay: Duration
    @ObservationIgnored private var pendingSave: Task<Void, Never>?
    /// Counts snapshots, so an older one never lands after a newer one.
    @ObservationIgnored private var generation = 0

    /// The sidecar of `library`'s folder.
    public convenience init(library: PhotoStore) {
        self.init(folder: library.folder)
    }

    init(folder: URL, saveDelay: Duration = EditSession.saveDelay) {
        writer = Writer(fileURL: folder.appending(path: LabFileName.sidecar))
        self.saveDelay = saveDelay
        load()
    }

    public func data(for id: PhotoRecord.ID) -> LabPhotoData { photos[id] ?? LabPhotoData() }

    public func update(_ id: PhotoRecord.ID, _ change: (inout LabPhotoData) -> Void) {
        var data = data(for: id)
        change(&data)
        guard data != photos[id] ?? LabPhotoData() else { return }
        photos[id] = data.isEmpty ? nil : data
        scheduleSave()
    }

    /// Keeps how a photo was captured; fits `CameraModel.captureRecorder`.
    public func record(_ info: CaptureInfo, for id: PhotoRecord.ID) {
        update(id) { $0.capture = info }
    }

    /// Forgets a deleted photo.
    public func remove(_ id: PhotoRecord.ID) {
        guard photos.removeValue(forKey: id) != nil else { return }
        scheduleSave()
    }

    /// Forgets every photo not in `ids` (deleted from the library).
    public func prune(keeping ids: some Sequence<PhotoRecord.ID>) {
        let kept = Set(ids)
        let count = photos.count
        photos = photos.filter { kept.contains($0.key) }
        if photos.count != count { scheduleSave() }
    }

    /// The other frames captured by the same shutter press as `id`, in capture order.
    public func pairMates(of id: PhotoRecord.ID) -> [LabPairMate] {
        guard let pair = photos[id]?.capture?.pair else { return [] }
        return photos.compactMap { other, data in
            guard other != id, let mate = data.capture?.pair, mate.id == pair.id else { return nil }
            return LabPairMate(id: other, index: mate.index, gapSeconds: mate.gapSeconds)
        }
        .sorted { $0.index < $1.index }
    }

    /// Writes the latest state now, on the caller: when it returns, that state is on disk (or `lastError` says why
    /// not), and no older debounced write can replace it. It may wait for a debounced write already under way.
    public func flush() {
        pendingSave?.cancel()
        pendingSave = nil
        guard keptFileError == nil else { return }
        report(writer.write(photos, generation: nextGeneration()))
    }

    /// Debounced as `EditSession` debounces an edit's save.
    private func scheduleSave() {
        pendingSave?.cancel()
        guard keptFileError == nil else { return }
        pendingSave = Task { [weak self, saveDelay] in
            try? await Task.sleep(for: saveDelay)
            guard !Task.isCancelled, let self else { return }
            let result = await writer.save(photos, generation: nextGeneration())
            report(result)
        }
    }

    private func nextGeneration() -> Int {
        generation += 1
        return generation
    }

    /// A stale write (nil) changes nothing.
    private func report(_ result: Result<Void, any Error>?) {
        switch result {
        case .success: lastError = nil
        case .failure(let error): lastError = "The lab sidecar couldn't be saved: \(error.localizedDescription)"
        case nil: break
        }
    }

    private func load() {
        let saved: Data
        do {
            saved = try Data(contentsOf: fileURL)
        } catch CocoaError.fileReadNoSuchFile {
            return
        } catch {
            keepFile("The lab sidecar couldn't be read, so the lab won't save: \(error.localizedDescription)")
            return
        }
        guard let file = try? LabCoding.decoder.decode([String: LabPhotoData].self, from: saved) else {
            do {
                try FileManager.default.setAside(fileURL, prefix: LabFileName.unreadableSidecarPrefix)
            } catch {
                keepFile("The lab sidecar is damaged and couldn't be moved aside, so the lab won't save: \(error.localizedDescription)")
            }
            return
        }
        photos = Dictionary(
            file.compactMap { key, value in UUID(uuidString: key).map { ($0, value) } }, uniquingKeysWith: { first, _ in first })
    }

    private func keepFile(_ reason: String) {
        keptFileError = reason
        lastError = reason
    }

    /// Encodes and writes snapshots, newest wins: a snapshot older than the last one written is dropped.
    private final class Writer: Sendable {
        let fileURL: URL
        private let lastGeneration = Mutex(0)

        init(fileURL: URL) { self.fileURL = fileURL }

        @concurrent func save(_ photos: [PhotoRecord.ID: LabPhotoData], generation: Int) async -> Result<Void, any Error>? {
            write(photos, generation: generation)
        }

        /// Nil when a newer snapshot was already written.
        func write(_ photos: [PhotoRecord.ID: LabPhotoData], generation: Int) -> Result<Void, any Error>? {
            lastGeneration.withLock { last in
                guard generation > last else { return nil }
                last = generation
                let file = Dictionary(uniqueKeysWithValues: photos.map { ($0.key.uuidString, $0.value) })
                return Result {
                    try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try LabCoding.encoder.encode(file).write(to: fileURL, options: .atomic)
                }
            }
        }
    }
}
