import EmulsionKit
import EmulsionUI
import SwiftUI

struct EditorToolbar: ToolbarContent {
    let session: EditSession
    @Binding var isComparing: Bool
    let showsAdjustments: Bool
    let showsLookTray: Bool
    /// A folded Duo's side bar has no room for every button, and the system would hide Crop and Adjust.
    let isTight: Bool
    @Binding var showsLooks: Bool
    @Binding var showsCrop: Bool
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
        ToolbarItemGroup(placement: .bottomBar) {
            Button("Crop", systemImage: "crop.rotate") { showsCrop = true }
                .disabled(isComparing || showsLookTray)
            adjustmentButton
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Toggle("Compare", systemImage: "square.split.2x1", isOn: $isComparing)
                .tint(.white)
            if !isTight { resetButton }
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
            .alert(exportResult?.message ?? "", isPresented: Binding(isPresenting: $exportResult)) {}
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
            if isTight { resetButton }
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

    private var resetButton: some View {
        Button("Reset Edits", systemImage: "arrow.counterclockwise") { session.reset() }
            .disabled(!session.isEdited || showsLookTray)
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
            exportResult = .failed(error.localizedDescription)
        }
    }
}

extension View {
    /// Adds the editor's toolbar, telling it whether its bar stands at the side of the screen.
    @ViewBuilder
    func editorToolbar(_ toolbar: @escaping (_ isVertical: Bool) -> EditorToolbar) -> some View {
        if #available(iOS 27.1, *) {
            modifier(EdgeReadingToolbar(toolbar: toolbar))
        } else {
            self.toolbar { toolbar(false) }
        }
    }
}

@available(iOS 27.1, *)
private struct EdgeReadingToolbar: ViewModifier {
    let toolbar: (Bool) -> EditorToolbar
    @Environment(\.toolbarVerticalEdge) private var verticalEdge

    func body(content: Content) -> some View {
        content.toolbar { toolbar(verticalEdge != nil) }
    }
}
