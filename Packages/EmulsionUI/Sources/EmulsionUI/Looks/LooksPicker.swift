import EmulsionCore
import EmulsionKit
import SwiftUI
import UniformTypeIdentifiers

struct LooksPicker: View {
    let session: EditSession
    @Environment(RecipeStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var isSaving = false
    @State private var isImporting = false
    @State private var name = ""
    @State private var errorMessage: String?
    @State private var deleting: Recipe?
    // The Mac sheet at its smallest usable size.
    private let minimumSheetSize = CGSize(width: 300, height: 320)

    var body: some View {
        NavigationStack {
            collection
                .navigationTitle("Looks")
                .toolbar { toolbar }
                .alert("Save Look", isPresented: $isSaving) {
                    TextField("Name", text: $name)
                    Button("Cancel", role: .cancel) {}
                    Button("Save") { perform { try store.save(name: name, adjustments: session.adjustments) } }
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } message: {
                    Text("Save these adjustments to use on another photo. Each photo keeps its own grain pattern.")
                }
                .alert("Couldn't Complete Action", isPresented: Binding(isPresenting: $errorMessage)) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text(errorMessage ?? "")
                }
                .confirmationDialog(
                    "Delete this saved look?", isPresented: Binding(isPresenting: $deleting), titleVisibility: .visible,
                    presenting: deleting
                ) { recipe in
                    Button("Delete Look", role: .destructive) {
                        perform { try store.delete(recipe) }
                    }
                } message: { _ in
                    Text("Photos already using these adjustments keep their edits.")
                }
                .fileImporter(isPresented: $isImporting, allowedContentTypes: [.json], allowsMultipleSelection: false) { result in
                    perform {
                        if let url = try result.get().first { try store.importRecipe(at: url) }
                    }
                }
        }
        .tint(.primary)
        .frame(minWidth: minimumSheetSize.width, minHeight: minimumSheetSize.height)
    }

    private var collection: some View {
        ScrollViewReader { proxy in
            lookList
                .onChange(of: store.recipes.last?.id) { _, id in
                    if let id { proxy.scrollTo(id, anchor: .center) }
                }
        }
    }

    private var lookList: some View {
        List {
            Section {
                sectionTitle("Emulsion")
                ForEach(CuratedLooks.recipes) { recipe in row(recipe) }
            } footer: {
                Text(
                    "Artistic looks made with Emulsion's film and digicam processes. Applying a look replaces the adjustment values and keeps your original photo."
                )
                .accessibilityIdentifier("looks-footer")
            }
            Section {
                sectionTitle("Your Looks")
                if store.recipes.isEmpty {
                    Text("Save your current edit as a look, or import one to make it yours.")
                }
                ForEach(store.recipes) { recipe in row(recipe, canDelete: true) }
            }
            if let loadError = store.loadError {
                Section { Text(loadError.localizedDescription) }
            }
        }
        .scrollEdgeEffectStyle(.hard, for: .all)
        .accessibilityIdentifier("looks-collection")
    }

    private func sectionTitle(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .bold()
            .accessibilityAddTraits(.isHeader)
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) { Button("Done", systemImage: "checkmark") { dismiss() } }
        ToolbarItemGroup(placement: .primaryAction) {
            Button("Import Look", systemImage: "square.and.arrow.down") { isImporting = true }
                .disabled(store.loadError != nil)
            Button("Save Look", systemImage: "plus") {
                name = ""
                isSaving = true
            }
            .disabled(store.loadError != nil)
        }
    }

    private func row(_ recipe: Recipe, canDelete: Bool = false) -> some View {
        RecipeRow(recipe: recipe, isApplied: recipe.matches(session.adjustments), canDelete: canDelete) {
            session.apply(recipe)
            dismiss()
        } delete: {
            deleting = recipe
        }
    }

    private func perform<T>(_ action: () throws -> T) {
        do { _ = try action() } catch { errorMessage = error.localizedDescription }
    }
}

private struct RecipeRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let recipe: Recipe
    let isApplied: Bool
    let canDelete: Bool
    let apply: () -> Void
    let delete: () -> Void

    var body: some View {
        rowLayout {
            Button(action: apply) {
                HStack(spacing: FilmLabLayout.gap) {
                    VStack(alignment: .leading, spacing: FilmLabLayout.hairline) {
                        Text(recipe.name).font(.headline)
                        if !recipe.summary.isEmpty { Text(recipe.summary).font(.subheadline) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if isApplied { Image(systemName: "checkmark").accessibilityLabel("Applied") }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Apply look and return to your photo")
            Menu {
                ShareLink(item: RecipeTransfer(recipe: recipe), preview: SharePreview(recipe.name)) {
                    Label("Share Look", systemImage: "square.and.arrow.up")
                }
                if canDelete { Button("Delete Look", systemImage: "trash", role: .destructive, action: delete) }
            } label: {
                Image(systemName: "ellipsis")
                    .frame(minWidth: FilmLabLayout.minimumControlHeight, minHeight: FilmLabLayout.minimumControlHeight)
            }
            .accessibilityLabel(Text("Options for \(recipe.name)"))
            .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : nil, alignment: .trailing)
        }
        .padding(.vertical, FilmLabLayout.hairline)
    }

    private var rowLayout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading))
            : AnyLayout(HStackLayout())
    }
}
