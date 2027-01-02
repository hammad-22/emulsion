import EmulsionCore
import EmulsionKit
import EmulsionUI
import SwiftUI

struct SettingsScreen: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @State private var accessError: (any Error)?

    var body: some View {
        @Bindable var settings = settings
        NavigationStack {
            Form {
                Section {
                    Toggle("Save Captures to Photos", isOn: autoSave)
                } header: {
                    Text("Camera")
                } footer: {
                    Text("Each photo you take is also added to Photos with its look. The original stays in Emulsion.")
                }
                Section {
                    Picker("Format", selection: $settings.format) {
                        ForEach([Renderer.ExportFormat.heic, .jpeg], id: \.self) { Text($0.title) }
                    }
                    Toggle("Include Location", isOn: $settings.includeLocationOnExport)
                } header: {
                    Text("Export")
                } footer: {
                    Text(
                        "HEIC keeps 10-bit color in a smaller file. JPEG is 8-bit and opens almost everywhere. Location is where the photo was taken, if the original has it."
                    )
                }
                Section {
                    NavigationLink("Acknowledgments") { AcknowledgmentsView() }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") { dismiss() }
                }
            }
            .alert(accessError?.localizedDescription ?? "", isPresented: Binding(isPresenting: $accessError)) {
                PhotosAccessActions(isDenied: accessError?.isPhotosAccessDenied == true)
            }
        }
    }

    private var autoSave: Binding<Bool> {
        Binding {
            settings.autoSave
        } set: { isOn in
            guard isOn else { return settings.turnOffAutoSave() }
            Task {
                do { try await settings.turnOnAutoSave() } catch { accessError = error }
            }
        }
    }
}
