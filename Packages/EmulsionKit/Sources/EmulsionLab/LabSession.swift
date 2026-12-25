import CoreGraphics
import EmulsionCore
import EmulsionKit
import Foundation
import Observation

/// One photo open in the lab (MOV-179), for its screens to bind to. The ordinary edit goes through `EditSession`, so
/// the library still records it as any edit; the tuning, slots and hold mode go to the lab's sidecar only.
@MainActor @Observable
public final class LabSession {
    public let editor: EditSession
    public let measurements: LabMeasurements
    private let sidecar: LabSidecarStore
    private let store: PhotoStore
    /// Whether this session made `editor`, and so closes it; an editor screen's own session stays open.
    private let ownsEditor: Bool

    /// The tuning being judged; stored in the sidecar, and what the editor's Save to Photos develops with.
    public private(set) var tuning: LabTuning {
        didSet {
            editor.exportTuning = tuning
            sidecar.update(photo.id) { [tuning] in $0.tuning = tuning }
        }
    }
    public var slots: LabSlots {
        didSet { sidecar.update(photo.id) { [slots] in $0.slots = slots } }
    }
    /// What holding the photo shows.
    public var holdMode: LabHoldMode {
        didSet { sidecar.update(photo.id) { [holdMode] in $0.holdMode = holdMode } }
    }
    public var viewMode: LabViewMode = .normal
    public var viewGainStops = 0.0
    /// The look this photo was last left on in the lab, from the sidecar: `look`'s last fallback.
    private let rememberedLook: Recipe?
    /// How the photo was captured, read once: it doesn't change while the photo is open.
    public let capture: CaptureInfo?
    /// The other frames of the same shutter press, read once.
    public let pairMates: [LabPairMate]
    /// The photo's short side over its long side, for naming the light leak's causes; from the capture when known,
    /// else set by the screen once it has rendered the photo.
    public var photoAspect: Double?

    /// The lab on a photo the editor screen already has open: its edits go through `editor`, which the screen owns and
    /// closes, so both edit the same photo.
    public convenience init(
        editor: EditSession, store: PhotoStore, sidecar: LabSidecarStore, measurements: LabMeasurements = LabMeasurements()
    ) {
        self.init(editor: editor, ownsEditor: false, store: store, sidecar: sidecar, measurements: measurements)
    }

    /// The lab on its own session of `photo`, which `close()` closes.
    public convenience init(
        photo: PhotoRecord, store: PhotoStore, sidecar: LabSidecarStore, measurements: LabMeasurements = LabMeasurements()
    ) {
        self.init(
            editor: EditSession(photo: photo, store: store), ownsEditor: true, store: store, sidecar: sidecar,
            measurements: measurements)
    }

    private init(
        editor: EditSession, ownsEditor: Bool, store: PhotoStore, sidecar: LabSidecarStore, measurements: LabMeasurements
    ) {
        let photo = editor.photo
        self.editor = editor
        self.ownsEditor = ownsEditor
        self.store = store
        self.sidecar = sidecar
        self.measurements = measurements
        let saved = sidecar.data(for: photo.id)
        tuning = saved.tuning
        editor.exportTuning = saved.tuning
        slots = saved.slots
        holdMode = saved.holdMode
        rememberedLook = saved.lookID.flatMap { id in Self.looks.first { $0.id == id } }
        capture = saved.capture
        sidecar.prune(keeping: store.photos.map(\.id))
        pairMates = sidecar.pairMates(of: photo.id)
        photoAspect = saved.capture.flatMap(Self.aspect)
    }

    /// The looks the lab knows: its own, then the curated ones.
    private static let looks = LabLooks.recipes + CuratedLooks.recipes

    public var photo: PhotoRecord { editor.photo }

    /// The look the reference values are: the one last applied in the editor (here or on the editor's own screen), else
    /// the first the edit matches, else the one this photo was last left on.
    public var look: Recipe? {
        editor.appliedLook.map(known) ?? Self.looks.first { $0.matches(editor.adjustments) } ?? rememberedLook
    }

    /// The lab's own copy of `recipe` when it is one of `looks` saved again under a new ID (as the lab seeds the
    /// provisional look into the recipe store): same name, same values. Else `recipe`.
    private func known(_ recipe: Recipe) -> Recipe {
        let current = editor.adjustments
        return Self.looks.first { $0.id == recipe.id }
            ?? Self.looks.first { $0.name == recipe.name && $0.applying(to: current) == recipe.applying(to: current) }
            ?? recipe
    }
    public var url: URL { editor.url }

    /// The photo's edit and tuning; setting it writes the adjustments to the library and the tuning to the sidecar.
    public var edit: LabEdit {
        get { LabEdit(adjustments: editor.adjustments, tuning: tuning) }
        set {
            let clamped = newValue.clamped()
            if editor.adjustments != clamped.adjustments { editor.adjustments = clamped.adjustments }
            if tuning != clamped.tuning { tuning = clamped.tuning }
        }
    }

    /// What the reference values are: the look's adjustments on this photo (else its default edit), approved tuning.
    public var reference: LabEdit { reference(for: look) }

    private func reference(for look: Recipe?) -> LabEdit {
        LabEdit(adjustments: look?.applying(to: editor.adjustments) ?? .defaults(for: photo.id), tuning: .approved)
    }

    /// The groups with controls for the current edit: none for a digicam edit.
    public var groups: [LabControlGroup] { LabControlGroup.allCases.filter { !$0.controls(for: edit).isEmpty } }
    /// The group's controls for the current edit, resting on `reference`, so Reset, the detent and "Reset to approved"
    /// agree.
    public func controls(for group: LabControlGroup) -> [LabControl] {
        let reference = reference
        return group.controls(for: edit).map { $0.resting(on: reference) }
    }

    /// What a screen hands its photo views: the tuning, the comparison for the hold mode (nil: the original) and the
    /// view mode, normal for a digicam edit (one-effect views are film only).
    public var render: RenderVariant {
        let edit = edit
        let view = edit.adjustments.process == .film ? viewMode : .normal
        let comparison = holdMode.edit(holding: edit).map {
            RenderVariant.Comparison(adjustments: $0.adjustments, tuning: $0.tuning)
        }
        return RenderVariant(
            tuning: tuning, comparison: comparison, isolating: view.isolatedEffect, isolationGainStops: viewGainStops)
    }

    public var readoutText: String {
        let look = look
        return LabReadout.text(
            edit: edit, reference: reference(for: look), look: look?.name, capture: capture, photoName: photo.fileName,
            aspect: photoAspect)
    }

    /// The readout with the settings as one line of JSON at the end, to paste into a note or an issue.
    public func copyableReadout() -> String { readoutText + "settings: " + settingsFile().exifComment() + "\n" }

    public func settingsFile() -> LabSettingsFile {
        LabSettingsFile(edit: edit, capture: capture, look: look?.name)
    }

    public func resetToApproved(_ group: LabControlGroup) {
        edit.resetToApproved(group, reference: reference.adjustments)
    }

    public func reseed() { edit.reseedGrain() }

    public func shuffleLeak() { edit.adjustments.shuffleLightLeak() }

    /// Applies a look's adjustments through the editor and remembers it for this photo; the tuning stays.
    public func apply(_ recipe: Recipe) {
        editor.apply(recipe)
        rememberLook()
    }

    public func save(to slot: LabSlots.Slot) {
        slots.save(edit, to: slot)
    }

    /// The saved slot the photo shows now: the one whose edit, applied to this photo, is the current edit; nil once the
    /// edit has moved away from both. `slots.active` is only the slot last saved or switched to.
    public var showingSlot: LabSlots.Slot? {
        let current = edit
        return LabSlots.Slot.allCases.first { slots.applying($0, to: current) == current }
    }

    /// Switches to the other saved slot, keeping the photo's seed and white balance.
    public func toggleSlot() {
        var changed = slots
        guard let applied = changed.toggle(applyingTo: edit) else { return }
        slots = changed
        edit = applied
    }

    /// A full-size export with the settings in its Exif user comment, timed and logged, and the settings file to share
    /// beside it; nil when the edit changed while it rendered, since they no longer describe the photo.
    public func exportWithSettings(format: Renderer.ExportFormat) async throws -> (image: Data, settings: Data)? {
        let settings = settingsFile()
        let image = try await measurements.measureExport(
            store.renderService, url: url, edit: settings.edit, format: format, comment: settings.exifComment())
        await exportGate?()
        guard edit == settings.edit else { return nil }
        return (image, try settings.encoded())
    }

    /// Awaited once an export has rendered; for tests, to change the edit meanwhile.
    var exportGate: (@Sendable () async -> Void)?

    /// Saves the lab's data and, when this session made its editor, closes that too; a screen's own editor goes back to
    /// saving with the approved tuning. Call when the lab goes away.
    public func close() {
        rememberLook()
        sidecar.flush()
        if ownsEditor { editor.close() } else { editor.exportTuning = .approved }
    }

    private func rememberLook() {
        let id = look?.id
        sidecar.update(photo.id) { $0.lookID = id }
    }

    private static func aspect(_ capture: CaptureInfo) -> Double? {
        guard let width = capture.rawPixelWidth, let height = capture.rawPixelHeight, width > 0, height > 0 else { return nil }
        return Double(min(width, height)) / Double(max(width, height))
    }
}
