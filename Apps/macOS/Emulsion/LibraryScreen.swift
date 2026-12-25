import EmulsionCore
import EmulsionKit
import EmulsionUI
import SwiftUI
import UniformTypeIdentifiers

struct LibraryScreen: View {
    @Environment(PhotoStore.self) private var store
    @Environment(\.renderService) private var renderer
    @AppStorage(PhotoRatings.key) private var ratings = Data()
    @State private var exporting = false
    @State private var columns = NavigationSplitViewVisibility.all
    @State private var collection = Collection.all
    @State private var selection = LibrarySelection()
    @State private var pendingDeletion: Set<UUID> = []
    @State private var savedToPhotos = false
    @State private var thumbnailWidth = 282.0
    @State private var oldestFirst = false
    @State private var session: EditSession?
    @State private var copied: Recipe?
    @State private var importing = false
    @State private var busy = false
    @State private var failure: String?
    @State private var inspector = true
    @State private var strip = true
    @State private var scopes = ScopeDisplay()

    private enum Collection: CaseIterable {
        case all, edited, raw, selects
        var title: LocalizedStringKey {
            switch self {
            case .all: "All Photos"
            case .edited: "Edited"
            case .raw: "RAW"
            case .selects: "Selects"
            }
        }
        var symbol: String {
            switch self {
            case .all: "photo.stack"
            case .edited: "slider.horizontal.3"
            case .raw: "camera.aperture"
            case .selects: "star.fill"
            }
        }
        func includes(_ photo: PhotoRecord, rating: Int) -> Bool {
            switch self {
            case .all: true
            case .edited: photo.isEdited
            case .raw: photo.isRAW
            case .selects: rating > 0
            }
        }
    }

    /// In the order shown.
    private var frames: [LibraryFrame] {
        let ratingValues = PhotoRatings.decode(ratings)
        let newestFirst: [LibraryFrame] = store.photos.enumerated().compactMap { index, photo in
            guard collection.includes(photo, rating: ratingValues[photo.id, default: 0]) || photo.id == session?.photo.id else {
                return nil
            }
            return LibraryFrame(photo: photo, number: store.photos.count - index, rating: ratingValues[photo.id, default: 0])
        }
        return oldestFirst ? newestFirst.reversed() : newestFirst
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            sidebar
        } detail: {
            Group {
                if let session {
                    PhotoEditor(
                        session: session, frames: frames, copied: $copied,
                        inspector: $inspector, strip: $strip, scopes: $scopes, open: open,
                        export: export, saveToPhotos: saveToPhotos, delete: { pendingDeletion = [session.photo.id] },
                        exporting: exporting, rate: rate
                    )
                    .id(session.photo.id)
                } else if store.photos.isEmpty {
                    welcome
                } else {
                    LibraryContactSheet(
                        title: collection.title, symbol: collection.symbol, frames: frames, selection: selection,
                        thumbnailWidth: $thumbnailWidth, oldestFirst: $oldestFirst,
                        open: { store.photo($0).map(open) }, rate: rate,
                        delete: { pendingDeletion = $0 })
                }
            }
            .navigationTitle(collection.title)
            .navigationSubtitle("^[\(frames.count) photo](inflect: true)")
            .toolbar {
                ToolbarItem(placement: .navigation) {
                    if session != nil {
                        Button("Library", systemImage: "square.grid.2x2") { browse() }
                    }
                }
                ToolbarItem {
                    if busy || (exporting && session == nil) {
                        ProgressView().controlSize(.small)
                    } else {
                        Button("Import Files", systemImage: "square.and.arrow.down") { importing = true }
                    }
                }
            }
        }
        .tint(LibraryPalette.amber)
        .frame(minWidth: 960, minHeight: 600)
        .onDisappear {
            session?.close()
            session = nil
        }
        .onChange(of: collection) { browse() }
        .onChange(of: frames.map(\.id), initial: true) { _, shown in selection.show(shown) }
        .focusedSceneValue(\.libraryActions, actions)
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            guard !files.isEmpty, !busy else { return false }
            importFiles(files)
            return true
        }
        .confirmationDialog(
            "Delete ^[\(pendingDeletion.count) photo](inflect: true)?",
            isPresented: Binding {
                !pendingDeletion.isEmpty
            } set: {
                if !$0 { pendingDeletion = [] }
            }, presenting: pendingDeletion
        ) { ids in
            Button("Delete", role: .destructive) { delete(ids) }
        } message: { _ in
            Text("The original files and their edits are removed from Emulsion.")
        }
        .alert("Saved to Photos", isPresented: $savedToPhotos) {}
        .fileImporter(isPresented: $importing, allowedContentTypes: [.image], allowsMultipleSelection: true) { result in
            do { importFiles(try result.get()) } catch { failure = error.localizedDescription }
        }
        .alert("Couldn’t complete the action", isPresented: Binding(isPresenting: $failure), presenting: failure) { _ in
        } message: {
            Text($0)
        }
    }

    private var welcome: some View {
        VStack(spacing: 18) {
            Image(systemName: "camera.aperture").font(.system(size: 54)).foregroundStyle(.secondary)
            Text("Emulsion").font(.largeTitle.bold())
            Text("Import photos or start with the sample roll.").foregroundStyle(.secondary)
            HStack {
                Button("Import Files…") { importing = true }.buttonStyle(.glassProminent)
                Button("Try Sample Photos") {
                    busy = true
                    Task {
                        defer { busy = false }
                        do { try await store.addSamples() } catch { failure = error.localizedDescription }
                    }
                }.buttonStyle(.glass)
            }.controlSize(.large).disabled(busy)
        }
    }

    private var sidebar: some View {
        let ratingValues = PhotoRatings.decode(ratings)
        return List(selection: $collection) {
            Section("Library") {
                ForEach(Collection.allCases, id: \.self) { item in
                    Label {
                        Text(item.title)
                    } icon: {
                        Image(systemName: item.symbol)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(item == .selects ? LibraryPalette.amber : .secondary)
                            .frame(width: 24, height: 24)
                            .background(
                                item == .selects ? LibraryPalette.amber.opacity(0.14) : Color.primary.opacity(0.06),
                                in: .rect(cornerRadius: 6)
                            )
                    }
                    .badge(store.photos.count { item.includes($0, rating: ratingValues[$0.id, default: 0]) })
                    .tag(item)
                }
            }
        }
        .tint(LibraryPalette.amber)
        .navigationSplitViewColumnWidth(min: 172, ideal: 205, max: 280)
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button("Import Files", systemImage: "folder.badge.plus") { importing = true }
                PhotoImportButton { failure = $0.localizedDescription }.labelStyle(.iconOnly).help("Import from Photos")
            }
            .buttonStyle(.glass)
            .padding(.bottom)
        }
    }

    private func open(_ photo: PhotoRecord) {
        guard photo.id != session?.photo.id else { return }
        session?.close()
        selection.photos.click(photo.id, in: selection.shown)
        session = EditSession(photo: photo, store: store)
        columns = .detailOnly
    }

    private func rate(_ id: UUID, _ rating: Int) {
        ratings = PhotoRatings.setting(rating, for: id, in: ratings)
    }

    private func browse() {
        session?.close()
        session = nil
        columns = .all
    }

    private var actions: LibraryActions {
        var actions = LibraryActions(importFiles: busy ? nil : { importing = true })
        if let session {
            actions.showLibrary = browse
            if !exporting {
                actions.export = export
                if session.hasNegative { actions.exportForGrading = export }
                actions.saveToPhotos = saveToPhotos
            }
            actions.delete = { pendingDeletion = [session.photo.id] }
        } else {
            if !frames.isEmpty { actions.selectAll = { selection.photos.selectAll(selection.shown) } }
            if !selection.photos.ids.isEmpty { actions.delete = { pendingDeletion = selection.photos.ids } }
        }
        return actions
    }

    /// Deleting the open photo moves to the next one, or back to the library after the last.
    private func delete(_ ids: Set<UUID>) {
        if let session, ids.contains(session.photo.id) {
            let index = frames.firstIndex { $0.id == session.photo.id } ?? 0
            let neighbor = frames.dropFirst(index + 1).first ?? frames.prefix(index).last
            if let neighbor { open(neighbor.photo) } else { browse() }
        }
        Task {
            await store.delete(ids)
            for id in ids where store.photo(id) == nil { rate(id, 0) }
        }
    }

    private func saveToPhotos() {
        guard let session else { return }
        exporting = true
        Task {
            defer { exporting = false }
            do {
                try await session.saveToPhotos(format: .heic)
                savedToPhotos = true
            } catch { failure = error.localizedDescription }
        }
    }

    private func export(_ kind: PhotoExport) {
        guard let session else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [kind.contentType]
        if let note = kind.note { panel.message = note }
        panel.nameFieldStringValue = "Emulsion-\(session.photo.id.uuidString.prefix(8))"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        exporting = true
        Task { [adjustments = session.adjustments] in
            defer { exporting = false }
            do {
                let data = try await kind.data(of: session.url, adjustments, from: renderer)
                try await Self.write(data, to: url)
            } catch { failure = error.localizedDescription }
        }
    }

    @concurrent private static func write(_ data: Data, to url: URL) async throws {
        try data.write(to: url, options: .atomic)
    }

    private func importFiles(_ urls: [URL]) {
        busy = true
        browse()
        collection = .all
        Task {
            defer { busy = false }
            var errors: [String] = []
            for url in urls {
                do { try await store.add(Self.read(url)) } catch {
                    errors.append("\(url.lastPathComponent) — \(error.localizedDescription)")
                }
            }
            if !errors.isEmpty { failure = errors.joined(separator: "\n") }
        }
    }

    @concurrent private static func read(_ url: URL) async throws -> Data {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        return try Data(contentsOf: url)
    }
}

struct FrameThumbnail: View {
    @Environment(PhotoStore.self) private var store
    let photo: PhotoRecord
    var contentMode: ContentMode = .fill

    var body: some View {
        RenderedPhoto(
            url: store.url(for: photo), adjustments: photo.adjustments, contentMode: contentMode,
            maxPixels: RenderService.thumbnailMaxDimension
        )
        .clipShape(.rect(cornerRadius: 6))
        .overlay(alignment: .bottomTrailing) {
            if photo.isEdited {
                Image(systemName: "slider.horizontal.3").font(.caption).padding(4)
                    .foregroundStyle(.white).background(.black.opacity(0.65), in: .circle).padding(4)
                    .accessibilityLabel("Edited")
            }
        }
    }
}
