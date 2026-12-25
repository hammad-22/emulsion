import EmulsionCore
import Foundation
import Observation

/// Develops camera captures and adds them to Photos while `AppSettings.autoSave` is on. See
/// Packages/EmulsionKit/NOTES.md, "CaptureAutoSaver".
@MainActor @Observable
public final class CaptureAutoSaver {
    /// Set it to nil once shown.
    public var errorMessage: String?

    private let store: PhotoStore
    private let settings: AppSettings
    /// Adds a file to Photos, dated when the capture was taken: it may be developed days later.
    private let addToPhotos: @Sendable (Data, Date) async throws -> Void
    private var isPaused = false
    /// The capture being developed, which `pause()` puts back in line.
    private var developing: PhotoRecord.ID?
    @ObservationIgnored private(set) var work: Task<Void, Never>?
    /// Awaited once a capture has developed; for tests, to change things meanwhile.
    @ObservationIgnored var developedGate: (@Sendable () async -> Void)?

    init(
        store: PhotoStore, settings: AppSettings,
        addToPhotos: @escaping @Sendable (Data, Date) async throws -> Void = { try await PhotoLibrarySaver.save($0, takenAt: $1) }
    ) {
        self.store = store
        self.settings = settings
        self.addToPhotos = addToPhotos
    }

    func add(_ id: PhotoRecord.ID) {
        guard settings.autoSave else { return }
        settings.capturesToSave.append(id)
        saveNext()
    }

    /// Call when the app comes to the foreground; also saves what an earlier launch left.
    public func resume() {
        store.renderService.setInBackground(false)
        isPaused = false
        saveNext()
    }

    /// Call when the app goes to the background, where iOS refuses GPU work.
    public func pause() {
        store.renderService.setInBackground(true)
        isPaused = true
        guard let developing else { return }
        if settings.autoSave { settings.capturesToSave.insert(developing, at: 0) }
        self.developing = nil
    }

    private func saveNext() {
        guard work == nil else { return }
        work = Task {
            // Before the first export takes the render service, so the camera never waits for one to start.
            try? await store.renderService.prepareViewfinder()
            while !isPaused, !settings.capturesToSave.isEmpty {
                await untilNoPhotoIsOpen()
                guard !isPaused, !settings.capturesToSave.isEmpty else { continue }
                await save(settings.capturesToSave.removeFirst())
            }
            work = nil
        }
    }

    /// An export would hold up the editor's preview.
    private func untilNoPhotoIsOpen() async {
        let store = store
        for await isFree in Observations({ store.openPhoto == nil }) where isFree { break }
    }

    private func save(_ id: PhotoRecord.ID) async {
        guard let photo = store.photo(id) else { return }
        developing = id
        do {
            let developed: Result<Data, any Error>
            do {
                developed = .success(
                    try await store.renderService.export(
                        store.url(for: photo), photo.adjustments, format: settings.format, includeLocation: settings.includeLocationOnExport
                    ))
            } catch {
                developed = .failure(error)
            }
            await developedGate?()
            // Paused meanwhile: the render may have failed or lost its GPU, and the photo is back in line.
            guard developing == id else { return }
            developing = nil
            guard settings.autoSave, store.photo(id) != nil else { return }
            let data = try developed.get()
            // Back in line until Photos has it, in case the app is ended first.
            settings.capturesToSave.insert(id, at: 0)
            defer { settings.capturesToSave.removeAll { $0 == id } }
            try await addToPhotos(data, photo.created)
        } catch PhotoLibrarySaver.Failure.denied {
            settings.turnOffAutoSave()
            errorMessage = PhotoLibrarySaver.Failure.denied.localizedDescription
        } catch {
            errorMessage = String(localized: "A capture couldn't be added to Photos. It's still in your library.", bundle: .module)
        }
    }
}
