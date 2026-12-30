import EmulsionCore
import Foundation
import Observation

/// One photo open in the editor. Slider moves update `adjustments` at once (the preview
/// follows them); the library index is written once they rest, and on `close()`, so
/// leaving the editor mid-drag never loses the last change.
@MainActor @Observable
public final class EditSession {
    public let photo: PhotoRecord
    public var adjustments: Adjustments {
        get { edit.adjustments }
        set { change(to: Edit(adjustments: newValue, look: appliedLook)) }
    }
    /// The white balance a RAW photo was shot at, where its Temperature and Tint rulers rest unless
    /// the stock has a film balance (`Adjustments.filmWhiteBalance`);
    /// nil until `editorAppeared()` has read it, and for photos that aren't RAW.
    public private(set) var asShotWhiteBalance: CameraWhiteBalance?
    /// The look last applied in this session; nil until one is, and again after `reset()`.
    public var appliedLook: Recipe? { edit.look }
    public var canUndo: Bool { hasPendingEdit || available.undo }
    public var canRedo: Bool { !hasPendingEdit && available.redo }

    private struct Edit: Equatable {
        let adjustments: Adjustments
        let look: Recipe?
    }

    private var edit: Edit
    private var dragStart: Edit?
    private var hasPendingEdit: Bool { dragStart.map { $0 != edit } ?? false }
    private var available = (undo: false, redo: false)
    private let history = UndoManager()

    /// The engine tuning Save to Photos develops with: approved, unless the lab build is judging other values (MOV-179).
    /// Never stored with the photo.
    public var exportTuning: LabTuning = .approved

    private let store: PhotoStore
    @ObservationIgnored private(set) var pendingSave: Task<Void, Never>?
    /// Long enough to skip the writes during a drag, short enough to survive a crash.
    package static let saveDelay: Duration = .milliseconds(300)

    public init(photo: PhotoRecord, store: PhotoStore) {
        self.photo = photo
        self.store = store
        edit = Edit(adjustments: photo.adjustments, look: nil)
        history.groupsByEvent = false
        history.levelsOfUndo = 100  // Bound the number of whole edits held for the open photo.
        store.open(photo)
        store.measureGainMapHighlightsIfNeeded(of: photo.id)
    }

    /// Call from the editor's `.task`. Marks the photo open again (an editor that disappeared
    /// under another screen closed it) and reads a RAW photo's as-shot white balance, which gives
    /// the editor its White Balance rulers. The file is read off the main actor, whatever the
    /// record says: records saved before `isRAW` existed have it false.
    public func editorAppeared() async {
        // A `.task` cancelled before it ran (the editor left at once) still runs: it mustn't
        // mark a photo open after its editor closed it.
        guard !Task.isCancelled else { return }
        store.open(photo)
        guard asShotWhiteBalance == nil else { return }
        asShotWhiteBalance = await store.renderService.asShotWhiteBalance(url)
    }

    public var url: URL { store.url(for: photo) }

    /// True while there is something for `reset()` to undo.
    public var isEdited: Bool { adjustments != adjustments.defaultLookKeepingTheSeed }

    /// Back to the default look, with the RAW white balance as shot; the photo keeps its grain pattern.
    public func reset() {
        endAdjustment()
        change(to: Edit(adjustments: adjustments.defaultLookKeepingTheSeed, look: nil))
    }

    /// Replaces adjustment values only. Originals and this photo's grain pattern stay intact.
    public func apply(_ recipe: Recipe) {
        endAdjustment()
        change(to: Edit(adjustments: recipe.applying(to: adjustments), look: recipe))
    }

    /// Bracket a continuous adjustment with these calls, even if it spans multiple saves.
    public func beginAdjustment() {
        if dragStart == nil { dragStart = edit }
    }

    public func endAdjustment() {
        guard let start = dragStart else { return }
        dragStart = nil
        if start != edit { record(start) }
    }

    public func undo() {
        endAdjustment()
        history.undo()
        updateAvailability()
    }

    public func redo() {
        endAdjustment()
        history.redo()
        updateAvailability()
    }

    private func change(to next: Edit) {
        guard next != edit else { return }
        if dragStart == nil { record(edit) }
        edit = next
        scheduleSave()
    }

    private func record(_ previous: Edit) {
        // During undo and redo, UndoManager already owns the group for the inverse operation.
        let standalone = !history.isUndoing && !history.isRedoing
        if standalone { history.beginUndoGrouping() }
        history.registerUndo(withTarget: self) { session in session.change(to: previous) }
        if standalone {
            history.endUndoGrouping()
            updateAvailability()
        }
    }

    private func updateAvailability() {
        available = (history.canUndo, history.canRedo)
    }

    /// Writes any pending change now. Call when the editor may not come back (its window going
    /// inactive, the app quitting).
    public func save() {
        pendingSave?.cancel()
        pendingSave = nil
        store.update(photo.id, adjustments: adjustments)
    }

    /// Saves and lets go of the photo's RAW decoder. Call when the editor goes away.
    public func close() {
        save()
        dragStart = nil
        history.removeAllActions()
        updateAvailability()
        store.close(photo)
    }

    /// Develops at full resolution with the current edit and adds the result to Photos.
    public func saveToPhotos(format: Renderer.ExportFormat, includeLocation: Bool = false) async throws {
        try await PhotoLibrarySaver.save(exportData(format: format, includeLocation: includeLocation))
    }

    /// What `saveToPhotos` adds to Photos.
    func exportData(format: Renderer.ExportFormat, includeLocation: Bool = false) async throws -> Data {
        try await store.renderService.export(
            url, adjustments, format: format, tuning: exportTuning, includeLocation: includeLocation)
    }

    private func scheduleSave() {
        pendingSave?.cancel()
        pendingSave = Task { [weak self] in
            try? await Task.sleep(for: Self.saveDelay)
            guard !Task.isCancelled, let self else { return }
            store.update(photo.id, adjustments: adjustments)
        }
    }
}
