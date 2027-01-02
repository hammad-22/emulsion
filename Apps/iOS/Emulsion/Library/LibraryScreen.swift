import EmulsionKit
import EmulsionUI
import SwiftUI

struct LibraryScreen: View {
    /// Returns to the grid when it changes, to show a photo opened from another app.
    var openedFileCount = 0
    /// Shown by the owner, which outlives this screen: an import can fail after it closes.
    @Binding var importError: String?
    @Environment(PhotoStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(\.isPresented) private var isPresented
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var path: [PhotoRecord.ID] = []
    @State private var batch = LibraryBatch()
    @State private var selection = LibrarySelection()
    @State private var previewID: PhotoRecord.ID?
    @State private var showsSettings = false
    @State private var systemAppearance: ColorScheme?
    @Namespace private var editorTransition
    /// An even column count for the grid beside the preview (HIG, iPhone Duo inner display).
    private static let expandedColumnCount = 4

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if store.photos.isEmpty {
                    LibraryEmptyState(error: $importError)
                } else {
                    libraryContent
                }
            }
            .navigationTitle(selection.isActive ? selection.title : Text("Library"))
            .navigationSubtitle(photoCount)
            .navigationDestination(for: PhotoRecord.ID.self) { id in
                EditorScreen(photoID: id)
                    .navigationTransition(.zoom(sourceID: id, in: editorTransition))
            }
            .toolbar {
                if isPresented {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Camera", systemImage: "camera") { dismiss() }
                    }
                }
                if !selection.isActive {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Settings", systemImage: "gearshape") { showsSettings = true }
                    }
                }
                if !store.photos.isEmpty {
                    LibraryToolbar(selection: $selection, batch: batch) { importError.append($0) }
                }
            }
            .sheet(isPresented: $showsSettings) { SettingsScreen() }
            .deletionConfirmation($selection.pendingDeletion) { ids in
                selection = LibrarySelection()
                Task { await store.delete(ids) }
            }
            .onChange(of: store.photos.isEmpty) { _, isEmpty in
                if isEmpty { selection = LibrarySelection() }
            }
            .onChange(of: openedFileCount) {
                path = []
                previewID = nil
                showsSettings = false
            }
            .modifier(BatchPresentation(batch: batch))
            .importProgress(store.imports)
        }
        .importAnnouncements(store.imports)
        .background { SystemAppearanceReader(appearance: $systemAppearance) }
        // The editor is always dark. Inside a cover, going back to nil would leave the library dark (MOV-242).
        .preferredColorScheme(path.isEmpty ? systemAppearance : .dark)
    }

    private var libraryContent: some View {
        GeometryReader { geometry in
            if #available(iOS 27.1, *),
                geometry.isExpandedCanvas(horizontalSizeClass: horizontalSizeClass, verticalSizeClass: verticalSizeClass)
            {
                expandedLibrary
            } else {
                PhotoGrid(selection: $selection, transition: editorTransition, rolls: rolls, edit: openEditor) { id in
                    previewID = id
                    openEditor(id)
                }
            }
        }
    }

    @available(iOS 27.1, *)
    private var expandedLibrary: some View {
        ArrangementView {
            PhotoGrid(
                selection: $selection, transition: editorTransition, rolls: rolls, columnCount: Self.expandedColumnCount,
                previewID: shownPreviewID, edit: openEditor
            ) {
                previewID = $0
            }
        } secondary: {
            UnobscuredContent {
                LibraryPreview(photoID: shownPreviewID, isSelecting: selection.isActive, edit: openEditor)
            }
        }
        .arrangementViewStyle(.split)
    }

    /// Nil shows the plain grid.
    private var rolls: [PhotoRoll]? { settings.showsContactSheet ? PhotoRoll.rolls(of: store.photos) : nil }

    private func openEditor(_ id: PhotoRecord.ID) { path.append(id) }

    private var shownPreviewID: PhotoRecord.ID? {
        if let previewID, store.photo(previewID) != nil { return previewID }
        return store.photos.first?.id
    }

    private var photoCount: Text {
        store.photos.isEmpty ? Text("") : Text("^[\(store.photos.count) photo](inflect: true)")
    }
}

private struct LibraryToolbar: ToolbarContent {
    @Binding var selection: LibrarySelection
    let batch: LibraryBatch
    let onImportError: (any Error) -> Void
    @Environment(AppSettings.self) private var settings

    var body: some ToolbarContent {
        if selection.isActive {
            BatchActions(selection: $selection, batch: batch)
        } else {
            contactSheetToggle.preferVerticalAxis()
        }
        ToolbarItem(placement: .topBarTrailing) {
            if selection.isActive {
                Button("Done") { selection = LibrarySelection() }
                    .disabled(batch.isRunning)
                    #if DEBUG
                        .accessibilityIdentifier(
                            UIApplication.shared.isIdleTimerDisabled ? "Awake" : "AutoLock",
                            isEnabled: LaunchArgument.isPresent(LaunchArgument.slowBatch))
                    #endif
            } else {
                Button("Select") { selection.isActive = true }
            }
        }
        ToolbarSpacer(.flexible, placement: .bottomBar)
        importOrDelete.preferVerticalAxis()
    }

    private var contactSheetToggle: some ToolbarContent {
        ToolbarItem(placement: .bottomBar) {
            @Bindable var settings = settings
            Toggle("Contact Sheet", systemImage: "film", isOn: $settings.showsContactSheet)
        }
    }

    private var importOrDelete: some ToolbarContent {
        ToolbarItem(placement: .bottomBar) {
            if selection.isActive {
                Button("Delete", systemImage: "trash", role: .destructive) { selection.pendingDeletion = selection.photos }
                    .disabled(selection.photos.isEmpty)
            } else {
                PhotoImportButton(offersFiles: true, onError: onImportError)
            }
        }
    }
}

extension View {
    fileprivate func deletionConfirmation(
        _ pending: Binding<Set<PhotoRecord.ID>>, delete: @escaping (Set<PhotoRecord.ID>) -> Void
    ) -> some View {
        let count = pending.wrappedValue.count
        let title = count == 1 ? Text("Delete this photo?") : Text("Delete \(count) photos?")
        return confirmationDialog(
            title,
            isPresented: Binding(get: { !pending.wrappedValue.isEmpty }, set: { if !$0 { pending.wrappedValue = [] } }),
            titleVisibility: .visible
        ) {
            Button("^[Delete \(count) Photo](inflect: true)", role: .destructive) { delete(pending.wrappedValue) }
        } message: {
            Text("The original files and their edits are removed from Emulsion.")
        }
    }
}

/// Reads the appearance from the window's scene, which `preferredColorScheme` doesn't override.
private struct SystemAppearanceReader: UIViewRepresentable {
    @Binding var appearance: ColorScheme?

    func makeUIView(context: Context) -> SceneView { SceneView() }

    func updateUIView(_ view: SceneView, context: Context) {
        view.report = { appearance = $0 }
    }

    final class SceneView: UIView {
        var report: ((ColorScheme?) -> Void)?
        private weak var scene: UIWindowScene?
        private var registration: (any UITraitChangeRegistration)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let registration { scene?.unregisterForTraitChanges(registration) }
            scene = window?.windowScene
            registration = scene?.registerForTraitChanges([UITraitUserInterfaceStyle.self]) { [weak self] (scene: UIWindowScene, _) in
                self?.report?(ColorScheme(scene.traitCollection.userInterfaceStyle))
            }
            guard let scene else { return }
            // Not during the view update that added this view.
            Task { report?(ColorScheme(scene.traitCollection.userInterfaceStyle)) }
        }
    }
}
