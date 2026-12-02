#if LAB
    import EmulsionCore
    import EmulsionKit
    import EmulsionLab
    import EmulsionUI
    import SwiftUI
    import UIKit

    /// The lab's editor panel (MOV-189), one glass sheet with tabs. The effect tabs list the backend's controls through
    /// the editor's own `AdjustmentRuler`, so a control added to the backend appears with no view change.
    struct LabPanel: View {
        @Bindable var session: LabSession
        @Binding var showsNumbers: Bool

        @Environment(\.dismiss) private var dismiss
        @State private var tab = Tab.effect(.halation)

        var body: some View {
            NavigationStack {
                Form {
                    // A row, not a bar item: a short screen turns the sheet's bar vertical and drops what's in it.
                    Picker("Lab section", selection: $tab) {
                        ForEach(Tab.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .accessibilityIdentifier(AccessibilityID.labSections)
                    switch tab {
                    case .effect(let group): EffectSection(session: session, group: group)
                    case .compare: CompareSection(session: session)
                    case .numbers: NumbersSection(session: session, showsNumbers: $showsNumbers)
                    }
                    // Last, so the peek shows the tab's first controls.
                    if let capture = session.capture {
                        Section("Capture") { CaptureRow(capture: capture, mates: session.pairMates) }
                    }
                }
                .navigationTitle("Lab")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    // An icon: a short screen's vertical sheet bar shows only icon items. VoiceOver still reads "Done".
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done", systemImage: "checkmark") { dismiss() }.labelStyle(.iconOnly)
                    }
                }
            }
        }

        private enum Tab: Hashable, Identifiable, CaseIterable {
            case effect(LabControlGroup)
            case compare, numbers

            static let allCases: [Tab] = LabControlGroup.allCases.map(Tab.effect) + [.compare, .numbers]

            var id: Self { self }

            var title: String {
                switch self {
                case .effect(.lightLeak): "Leak"
                case .effect(let group): group.title
                case .compare: "Compare"
                case .numbers: "Numbers"
                }
            }
        }
    }

    /// How this photo was captured, and the other frames of its shutter press.
    private struct CaptureRow: View {
        let capture: CaptureInfo
        let mates: [LabPairMate]

        var body: some View {
            VStack(alignment: .leading, spacing: FilmLabLayout.hairline) {
                LabCaptureTag(capture: capture).accessibilityHidden(true)
                Text(capture.summary).font(.footnote)
                if let pair = capture.pair {
                    Text(pairText(pair)).font(.footnote).foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
        }

        private func pairText(_ pair: CaptureInfo.Pair) -> String {
            let gap = mates.compactMap(\.gapSeconds).max() ?? pair.gapSeconds
            let gapText = pair.count > 1 ? " · gap \(gap.map(LabCaptureTag.gapText) ?? "unknown")" : ""
            return "Frame \(pair.index + 1) of \(pair.count)\(gapText)"
        }
    }

    /// One effect's controls: a ruler per control with its note, then the group's buttons.
    private struct EffectSection: View {
        @Bindable var session: LabSession
        let group: LabControlGroup

        var body: some View {
            let controls = session.controls(for: group)
            if controls.isEmpty {
                Section { Text("The lab tunes film looks only; this edit uses the digicam process.").foregroundStyle(.secondary) }
            } else {
                Section {
                    ForEach(controls) { control in
                        VStack(alignment: .leading, spacing: FilmLabLayout.hairline) {
                            AdjustmentRuler(control: control, adjustments: $session.edit, isCompact: true)
                            Text(control.note).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    if group == .halation { MeasuredBrightnessRow() }
                } header: {
                    Text(group.title)
                } footer: {
                    if group == .halation {
                        Text("Rows whose note ends \u{201C}Not yet rendered\u{201D} change numbers, not the picture.")
                    }
                }
                Section { buttons }
            }
        }

        @ViewBuilder private var buttons: some View {
            switch group {
            case .grain:
                Button("Reseed", systemImage: "dice") { session.reseed() }
            case .lightLeak:
                Button("Shuffle", systemImage: "shuffle") { session.shuffleLeak() }
                    .disabled(session.edit.adjustments.lightLeak == 0)
                    .accessibilityLabel("Shuffle Light Leak")
                    .sensoryFeedback(.selection, trigger: session.edit.adjustments.lightLeakVariation)
                    .accessibilityIdentifier(AccessibilityID.labShuffle)
                LabeledContent("Causes", value: causes)
            case .halation:
                EmptyView()
            }
            Button("Reset \(group.title) to Approved", systemImage: "arrow.counterclockwise") { session.resetToApproved(group) }
                .disabled(isApproved)
        }

        private var isApproved: Bool {
            var approved = session.edit
            approved.resetToApproved(group, reference: session.reference.adjustments)
            return approved == session.edit
        }

        private var causes: String {
            guard session.edit.adjustments.lightLeak > 0 else { return "None" }
            guard let aspect = session.photoAspect else { return "Unknown frame shape" }
            let names = session.edit.lightLeakCauses(aspect: aspect)
            return names.isEmpty ? "None" : names.joined(separator: ", ")
        }
    }

    /// Reserved for measuring real highlight brightness (MOV-158), which isn't on this build.
    private struct MeasuredBrightnessRow: View {
        var body: some View {
            LabeledContent("Measured brightness", value: "Off")
                .disabled(true)
                .accessibilityHint("Reserved for MOV-158; not on this build")
        }
    }

    /// What holding shows, one effect alone, A and B, and getting the settings out.
    private struct CompareSection: View {
        @Bindable var session: LabSession

        @Environment(AppSettings.self) private var settings
        @State private var exported: LabExport?
        @State private var exportError: String?
        @State private var isExporting = false

        /// Half a stop: fine enough to find where an effect starts to show.
        private static let gainStep = 0.5

        var body: some View {
            Section("Hold to Compare") {
                Picker("Holding shows", selection: $session.holdMode) {
                    ForEach(LabHoldMode.allCases, id: \.self) { Text($0.title) }
                }
            }
            if !session.groups.isEmpty {
                Section {
                    Picker("Show", selection: $session.viewMode) {
                        ForEach(LabViewMode.allCases, id: \.self) { Text($0.title) }
                    }
                    if session.viewMode != .normal {
                        LabeledContent("Gain", value: "\(session.viewGainStops.formatted(.number.precision(.fractionLength(1)))) stops")
                        Slider(value: $session.viewGainStops, in: LabIsolatedEffect.gainStopsRange, step: Self.gainStep) {
                            Text("Gain")
                        }
                    }
                } header: {
                    Text("View")
                } footer: {
                    Text("One effect alone is drawn around mid-gray, at about twice the render cost.")
                }
            }
            Section("A / B") {
                HStack {
                    ForEach(LabSlots.Slot.allCases, id: \.self) { slot in
                        Button("Save \(slot.title)") { session.save(to: slot) }
                            .buttonStyle(.bordered)
                    }
                    Spacer()
                    Button("Switch") { session.toggleSlot() }
                        .buttonStyle(.borderedProminent)
                        .disabled(session.slots.a == nil || session.slots.b == nil)
                        .accessibilityIdentifier(AccessibilityID.labSwitchSlot)
                }
                LabeledContent("Showing", value: session.slots.active?.title ?? "Unsaved")
                    .accessibilityIdentifier(AccessibilityID.labActiveSlot)
            }
            Section("Settings") {
                Text(session.readoutText)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                Button("Copy Settings", systemImage: "doc.on.doc") { UIPasteboard.general.string = session.copyableReadout() }
                    .accessibilityIdentifier(AccessibilityID.labCopy)
                exportRow
            }
            // An export shows one edit; a change makes it stale.
            .onChange(of: session.edit) { exported = nil }
        }

        @ViewBuilder private var exportRow: some View {
            if let exported {
                ShareLink(items: [exported.photo, exported.settings]) {
                    Label("Share Photo and Settings", systemImage: "square.and.arrow.up")
                }
            } else {
                Button(isExporting ? "Exporting…" : "Export with Settings", systemImage: "square.and.arrow.up.on.square") {
                    Task { await export() }
                }
                .disabled(isExporting)
            }
            if let exportError { Text(exportError).font(.footnote).foregroundStyle(.red) }
        }

        private func export() async {
            isExporting = true
            defer { isExporting = false }
            do {
                let (image, settingsData) = try await session.exportWithSettings(format: settings.format)
                exported = try await LabExport.write(image: image, settings: settingsData, format: settings.format, name: session.photo.id)
                exportError = nil
            } catch {
                exportError = error.localizedDescription
            }
        }
    }

    /// An export's two files, written to the temporary folder to share.
    private struct LabExport {
        let photo: URL
        let settings: URL

        /// Off the main actor: a full-size photo is several megabytes.
        @concurrent static func write(image: Data, settings: Data, format: Renderer.ExportFormat, name: UUID) async throws -> LabExport {
            // A folder per export, so a new export never replaces files a share is still reading.
            let folder = URL.temporaryDirectory.appending(path: "lab-export-\(UUID().uuidString)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let photo = folder.appending(path: "\(name.uuidString).\(format == .heic ? "heic" : "jpg")")
            let settingsURL = folder.appending(path: "\(name.uuidString).json")
            try image.write(to: photo, options: .atomic)
            try settings.write(to: settingsURL, options: .atomic)
            return LabExport(photo: photo, settings: settingsURL)
        }
    }

    /// The numbers overlay switch, the numbers themselves, and the log.
    private struct NumbersSection: View {
        let session: LabSession
        @Binding var showsNumbers: Bool

        @Environment(\.renderService) private var renderService
        @State private var isMeasuring = false
        @State private var logNote: String?

        /// Renders per Measure: enough for a mean and a worst case without heating the phone.
        private static let measuredRenders = 5
        /// The editor's preview size on a large phone, in pixels; the drawn preview's own size isn't known here.
        private static let measuredDimension: CGFloat = 1600

        var body: some View {
            Section {
                Toggle("Show Numbers on Photo", isOn: $showsNumbers)
                    .accessibilityIdentifier(AccessibilityID.labNumbersToggle)
                Text(LabNumbers.preview(session.measurements)).font(.footnote.monospacedDigit())
                Text(LabNumbers.export(session.measurements)).font(.footnote.monospacedDigit())
                LabeledContent("Thermal state", value: session.measurements.thermalState)
                LabeledContent("Device", value: session.measurements.deviceModel)
            } footer: {
                Text(
                    "Previews drawn while you edit aren't timed. Measure renders the current edit \(Self.measuredRenders) times at \(Int(Self.measuredDimension)) px through the same render service."
                )
            }
            Section {
                Button(isMeasuring ? "Measuring…" : "Measure Preview", systemImage: "stopwatch") { Task { await measure() } }
                    .disabled(isMeasuring)
                Button("Add to Log", systemImage: "square.and.pencil") { Task { await log() } }
                    .disabled(session.measurements.lastPreviewMilliseconds == nil)
                if let url = session.measurements.log?.fileURL {
                    ShareLink(item: url) { Label("Share Log", systemImage: "square.and.arrow.up") }
                }
                if let logNote { Text(logNote).font(.footnote).foregroundStyle(.secondary) }
            }
        }

        private func measure() async {
            isMeasuring = true
            defer { isMeasuring = false }
            for _ in 0..<Self.measuredRenders {
                _ = try? await session.measurements.measurePreview(
                    renderService, url: session.url, adjustments: session.edit.adjustments, maxDimension: Self.measuredDimension,
                    render: session.render)
            }
        }

        private func log() async {
            do {
                try await session.measurements.logPreviews(edit: session.edit)
                logNote = "Added to the log."
            } catch {
                logNote = error.localizedDescription
            }
        }
    }
#endif
