import EmulsionCore
import EmulsionKit
import EmulsionUI
import SwiftUI

@MainActor @Observable
final class LibraryBatch {
    var copied: Recipe?
    var result: Result?
    private(set) var total = 0
    private(set) var finished = 0
    private var task: Task<Void, Never>?
    private(set) var isCanceling = false

    private var previousIdleTimerSetting: Bool?

    private func restoreIdleTimer() {
        guard let previousIdleTimerSetting else { return }
        UIApplication.shared.isIdleTimerDisabled = previousIdleTimerSetting
        self.previousIdleTimerSetting = nil
    }

    func cancel() {
        guard let task else { return }
        isCanceling = true
        task.cancel()
        restoreIdleTimer()
    }

    var isRunning: Bool { task != nil }

    struct Result {
        let title: Text
        let message: Text
        var undo: PhotoBatch.Undo?
        var denied = false
        var files: [URL] = []
    }

    func start(_ action: PhotoBatch, ids: Set<PhotoRecord.ID>, store: PhotoStore, settings: AppSettings) {
        guard !isRunning, !ids.isEmpty else { return }
        total = ids.count
        finished = 0
        previousIdleTimerSetting = UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled = true
        task = Task {
            defer {
                restoreIdleTimer()
                task = nil
                isCanceling = false
            }
            #if DEBUG
                if LaunchArgument.isPresent(LaunchArgument.slowBatch) {
                    try? await Task.sleep(for: .seconds(60))
                }
            #endif
            let summary = await action.run(on: ids, in: store, settings: settings) { finished = $0 }
            let skipped = total - summary.failed - summary.succeeded
            let title: Text
            if skipped > 0 {
                title = Text("Canceled")
            } else {
                switch action {
                case .save: title = Text("Save to Photos")
                case .share: title = Text("Share")
                case .apply: title = Text("Apply Edits")
                }
            }
            var message = Text("\(summary.succeeded) completed, \(summary.failed) failed.")
            if skipped > 0 { message = Text("\(message) \(skipped) skipped.") }
            // A share is all or nothing: stopping it drops the files already made.
            if case .share = action, skipped > 0 { message = Text("Nothing was shared.") }
            if let error = summary.errorToReport { message = Text("\(message)\n\(error.localizedDescription)") }
            result = Result(
                title: title, message: message, undo: summary.undo, denied: summary.errorToReport?.isPhotosAccessDenied == true,
                files: skipped == 0 ? summary.files : [])
        }
    }
}

struct BatchActions: ToolbarContent {
    @Binding var selection: LibrarySelection
    let batch: LibraryBatch
    @Environment(PhotoStore.self) private var store
    @Environment(RecipeStore.self) private var looks
    @Environment(AppSettings.self) private var settings

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .bottomBar) {
            Button("Save to Photos", systemImage: "square.and.arrow.down") { run(.save) }
                .disabled(selection.photos.isEmpty)
            Button("Share", systemImage: "square.and.arrow.up") { run(.share) }
                .disabled(selection.photos.isEmpty)
            Menu("Edits", systemImage: "slider.horizontal.3") {
                Menu("Apply Look", systemImage: "camera.filters") {
                    ForEach(CuratedLooks.recipes + looks.recipes) { look in
                        Button(look.name) { run(.apply(look)) }
                    }
                }
                Button("Copy Edits", systemImage: "doc.on.doc", action: copy)
                    .disabled(selection.photos.count != 1)
                Button("Paste Edits", systemImage: "doc.on.clipboard") {
                    if let copied = batch.copied { run(.apply(copied)) }
                }
                .disabled(batch.copied == nil)
            }
            .disabled(selection.photos.isEmpty)
        }
        .preferVerticalAxis()
    }

    private func run(_ action: PhotoBatch) {
        batch.start(action, ids: selection.photos, store: store, settings: settings)
    }

    private func copy() {
        guard let id = selection.photos.first, let photo = store.photo(id) else { return }
        do {
            batch.copied = try Recipe(name: String(localized: "Copied Edits"), adjustments: photo.adjustments)
            selection.photos = []
            batch.result = .init(title: Text("Edits Copied"), message: Text("Select photos, then choose Paste Edits."))
        } catch {
            batch.result = .init(title: Text("Couldn’t Copy Edits"), message: Text(error.localizedDescription))
        }
    }
}

struct BatchPresentation: ViewModifier {
    let batch: LibraryBatch
    @Environment(PhotoStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase

    private func restore(_ undo: PhotoBatch.Undo) {
        do { try undo.restore(in: store) } catch { store.lastError = error }
    }

    func body(content: Content) -> some View {
        let share = batch.result?.files.isEmpty == false
        content
            .disabled(batch.isRunning)
            .interactiveDismissDisabled(batch.isRunning)
            .photoProgress(
                Text("Processing \(min(batch.finished + 1, batch.total)) of \(batch.total)"),
                finished: batch.finished, total: batch.isRunning ? batch.total : 0, isCanceling: batch.isCanceling
            ) { batch.cancel() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { batch.cancel() }
            }
            .onDisappear { batch.cancel() }
            .alert(
                batch.result?.title ?? Text(""),
                isPresented: Binding(get: { batch.result != nil && !share }, set: { if !$0 { batch.result = nil } }),
                presenting: batch.result
            ) { result in
                if let undo = result.undo {
                    Button("Undo") { restore(undo) }
                }
                PhotosAccessActions(isDenied: result.denied)
            } message: { result in
                result.message
            }
            .sheet(isPresented: Binding(get: { share }, set: { if !$0 { batch.result = nil } })) {
                if let result = batch.result {
                    VStack(spacing: FilmLabLayout.space) {
                        result.message
                        ShareLink(items: result.files)
                            .buttonStyle(.glassProminent)
                        Button("Done") { batch.result = nil }
                    }
                    .padding()
                    .presentationDetents([.medium, .large])
                }
            }
    }
}
