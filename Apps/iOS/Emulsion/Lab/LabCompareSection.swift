#if LAB
    import EmulsionCore
    import EmulsionKit
    import EmulsionLab
    import SwiftUI
    import UIKit

    /// What holding shows, one effect alone, A and B, and getting the settings out.
    struct LabCompareSection: View {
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
                let showing = session.showingSlot?.title ?? "Current edit"
                LabeledContent("Showing", value: showing)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Showing")
                    .accessibilityValue(showing)
                    .accessibilityIdentifier(AccessibilityID.labShowingSlot)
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
            let edit = session.edit
            do {
                // Switch and the rulers stay live while it renders; an export of an earlier edit is never offered. Nil:
                // the edit changed during the render (`LabSession`); the check after writing covers the write.
                guard let result = try await session.exportWithSettings(format: settings.format) else { return }
                let written = try await LabExport.write(
                    image: result.image, settings: result.settings, format: settings.format, name: session.photo.id)
                guard session.edit == edit else { return }
                exported = written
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
#endif
