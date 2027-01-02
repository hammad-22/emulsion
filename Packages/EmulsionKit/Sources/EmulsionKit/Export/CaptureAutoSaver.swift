import EmulsionCore
import Foundation
import Observation

/// Develops camera captures and adds them to Photos while `AppSettings.autoSave` is on. See
/// Packages/EmulsionKit/NOTES.md, "CaptureAutoSaver".
@MainActor @Observable
public final class CaptureAutoSaver {
    public enum Failure: LocalizedError {
        case accessDenied
        case accessRestricted
        case notSaved

        public var errorDescription: String? {
            switch self {
            case .accessDenied:
                String(
                    localized:
                        "Save Captures to Photos is now off because Emulsion can't add photos. Allow it in the Settings app, then turn this on again.",
                    bundle: .module)
            case .accessRestricted:
                String(
                    localized:
                        "Save Captures to Photos is now off because adding to Photos is restricted on this device, for example by Screen Time.",
                    bundle: .module)
            case .notSaved:
                String(localized: "A capture couldn't be added to Photos. It's still in your library.", bundle: .module)
            }
        }
    }

    /// Set it to nil once shown.
    public var error: Failure?

    private let store: PhotoStore
    private let settings: AppSettings
    /// Adds a file to Photos, dated when the capture was taken: it may be developed days later.
    private let addToPhotos: @Sendable (Data, Date) async throws -> Void
    private var isPaused = false
    /// The capture being developed; `putBackInLine()` clears it.
    private var developing: PhotoRecord.ID?
    @ObservationIgnored private var develop: Task<Data, any Error>?
    /// Before each develop, so the library's thumbnail of a new or edited photo is asked for first: exports hold `RenderService`.
    private let headStart: Duration
    @ObservationIgnored private(set) var work: Task<Void, Never>?
    /// Awaited once a capture has developed; for tests, to change things meanwhile.
    @ObservationIgnored var developedGate: (@Sendable () async -> Void)?

    init(
        store: PhotoStore, settings: AppSettings, headStart: Duration = .seconds(0.5),
        addToPhotos: @escaping @Sendable (Data, Date) async throws -> Void = { try await PhotoLibrarySaver.save($0, takenAt: $1) }
    ) {
        self.store = store
        self.settings = settings
        self.headStart = headStart
        self.addToPhotos = addToPhotos
        store.largePreviewWillRender = { [weak self] in self?.putBackInLine() }
    }

    func add(_ id: PhotoRecord.ID) {
        guard settings.autoSave else { return }
        settings.capturesToSave.append(id)
        saveNext()
    }

    /// Call when the app comes to the foreground; also saves what an earlier launch left.
    public func resume() {
        isPaused = false
        saveNext()
    }

    /// Call when the app goes to the background, where iOS refuses GPU work.
    public func pause() {
        isPaused = true
        putBackInLine()
    }

    private func putBackInLine() {
        guard let developing else { return }
        if settings.autoSave { settings.capturesToSave.insert(developing, at: 0) }
        self.developing = nil
        develop?.cancel()
    }

    private func saveNext() {
        guard work == nil else { return }
        // As thumbnails are, so those already waiting render before the next export.
        work = Task(priority: .utility) {
            // Before the first export takes the render service, so the camera never waits for one to start.
            try? await store.renderService.prepareViewfinder()
            while !isPaused, !settings.capturesToSave.isEmpty {
                await untilNoPhotoIsOpen()
                // After the wait, so an edited photo's new thumbnail goes first too.
                try? await Task.sleep(for: headStart)
                // Another photo can open meanwhile.
                guard !isPaused, store.openPhoto == nil, !settings.capturesToSave.isEmpty else { continue }
                await save(settings.capturesToSave.removeFirst())
            }
            work = nil
        }
    }

    /// An export would hold up the editor's preview; opening a photo also puts one under way back in line.
    private func untilNoPhotoIsOpen() async {
        let store = store
        for await isFree in Observations({ store.openPhoto == nil }) where isFree { break }
    }

    private func save(_ id: PhotoRecord.ID) async {
        guard let photo = store.photo(id) else { return }
        developing = id
        do {
            let develop = Task(priority: .utility) { [settings, store] in
                try await store.renderService.export(
                    store.url(for: photo), photo.adjustments, format: settings.format, includeLocation: settings.includeLocationOnExport)
            }
            self.develop = develop
            let developed = await develop.result
            await developedGate?()
            // Back in line meanwhile: the render was canceled, or may have failed or lost its GPU.
            guard developing == id else { return }
            developing = nil
            guard settings.autoSave, store.photo(id) != nil else { return }
            let data = try developed.get()
            // Back in line until Photos has it, in case the app is ended first.
            settings.capturesToSave.insert(id, at: 0)
            defer { settings.capturesToSave.removeAll { $0 == id } }
            try await addToPhotos(data, photo.created)
        } catch let refusal as PhotoLibrarySaver.Failure {
            settings.turnOffAutoSave()
            error = refusal == .denied ? .accessDenied : .accessRestricted
        } catch {
            self.error = .notSaved
        }
    }
}
