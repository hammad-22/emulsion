import EmulsionKit
import EmulsionUI
import SwiftUI

struct EditorToolbar: ToolbarContent {
    let session: EditSession
    @Binding var isComparing: Bool
    let showsAdjustments: Bool
    let showsLookTray: Bool
    @Binding var showsLooks: Bool
    let toggleLookTray: () -> Void
    let toggleAdjustments: () -> Void

    @Environment(PhotoStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @State private var isExporting = false
    @State private var exportResult: ExportResult?
    @State private var isConfirmingDelete = false

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .bottomBar) {
            Button(showsLookTray ? "Hide Quick Looks" : "Quick Looks", systemImage: "film", action: toggleLookTray)
                .disabled(isComparing)
            LooksButton(session: session, isPresented: $showsLooks).disabled(isComparing || showsLookTray)
        }
        ToolbarSpacer(.flexible, placement: .bottomBar)
        ToolbarItem(placement: .bottomBar) {
            adjustmentButton
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Toggle("Compare", systemImage: "square.split.2x1", isOn: $isComparing)
                .tint(.white)
            Button("Reset Edits", systemImage: "arrow.counterclockwise") { session.reset() }
                .disabled(!session.isEdited || showsLookTray)
        }
        ToolbarSpacer(.fixed, placement: .topBarTrailing)
        ToolbarItem(placement: .topBarTrailing) {
            Button("Save to Photos", systemImage: "square.and.arrow.down") {
                Task { await export() }
            }
            .buttonStyle(.glassProminent)
            .tint(.white)
            .foregroundStyle(.black)
            .disabled(isExporting || showsLookTray)
            .alert(exportResult?.message ?? "", isPresented: Binding(isPresenting: $exportResult)) {
                PhotosAccessActions(isDenied: exportResult?.isAccessDenied == true)
            }
            .sensoryFeedback(trigger: exportResult) { _, result in result?.feedback }
        }
        ToolbarItem(placement: .topBarTrailing) {
            moreMenu
        }
    }

    /// Not `.secondaryAction`: the share sheet opens as a popover, and from the system overflow it has no source view and traps.
    private var moreMenu: some View {
        @Bindable var settings = settings
        return Menu("More", systemImage: "ellipsis") {
            ShareLink(
                item: PhotoExport(session: session, format: settings.format, includeLocation: settings.includeLocationOnExport),
                preview: SharePreview("Photo")
            ) {
                Label("Share…", systemImage: "square.and.arrow.up")
            }
            Toggle("Include Location", systemImage: "location", isOn: $settings.includeLocationOnExport)
            Button("Delete", systemImage: "trash", role: .destructive) { isConfirmingDelete = true }
        }
        .confirmationDialog("Delete this photo?", isPresented: $isConfirmingDelete) {
            Button("Delete Photo", role: .destructive) {
                Task {
                    await store.delete(session.photo.id)
                    dismiss()
                }
            }
        } message: {
            Text("The original file and its edits are removed from Emulsion.")
        }
    }

    private var adjustmentButton: some View {
        Button(action: toggleAdjustments) {
            Label(showsAdjustments ? "Hide Adjustments" : "Adjust", systemImage: "dial.low")
        }
        .titleInHorizontalToolbar()
    }

    private func export() async {
        isExporting = true
        defer { isExporting = false }
        do {
            try await session.saveToPhotos(format: settings.format, includeLocation: settings.includeLocationOnExport)
            exportResult = .saved
        } catch {
            exportResult = ExportResult(error)
        }
    }
}
