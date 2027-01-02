import EmulsionCore
import EmulsionKit
import PhotosUI
import SwiftUI

/// Imports the originals of photos picked from Photos, or from Files where offered; the rest still import when one fails.
public struct PhotoImportButton: View {
    @Environment(PhotoStore.self) private var store
    @State private var selection: [PhotosPickerItem] = []
    @State private var isPicking = false
    @State private var isPickingFiles = false
    private let offersFiles: Bool
    private let fillsWidth: Bool
    private let onError: (any Error) -> Void

    public init(offersFiles: Bool = false, fillsWidth: Bool = false, onError: @escaping (any Error) -> Void) {
        self.offersFiles = offersFiles
        self.fillsWidth = fillsWidth
        self.onError = onError
    }

    public var body: some View {
        control
            .photosPicker(isPresented: $isPicking, selection: $selection, matching: .images, preferredItemEncoding: .current)
            .onChange(of: selection) { _, items in
                guard !items.isEmpty else { return }
                selection = []
                // Unstructured, so the batch survives its first photo replacing the empty state.
                Task { await importPhotos(items) }
            }
            .fileImporter(isPresented: $isPickingFiles, allowedContentTypes: [.image], allowsMultipleSelection: true) { result in
                Task {
                    do { try await store.add(contentsOf: result.get()) } catch { onError(error) }
                }
            }
    }

    @ViewBuilder private var control: some View {
        if offersFiles {
            Menu {
                Button("Photos", systemImage: "photo.on.rectangle") { isPicking = true }
                Button("Files", systemImage: "folder") { isPickingFiles = true }
            } label: {
                label
            }
        } else {
            Button {
                isPicking = true
            } label: {
                label
            }
        }
    }

    private var label: some View {
        Label("Import", systemImage: "plus")
            .frame(maxWidth: fillsWidth ? .infinity : nil)
    }

    private func importPhotos(_ items: [PhotosPickerItem]) async {
        var firstError: (any Error)?
        for item in items {
            do {
                try Task.checkCancellation()
                guard let data = try await item.loadTransferable(type: Data.self) else { throw EmulsionError.unsupportedPhoto }
                try await store.add(data)
            } catch is CancellationError {
                break
            } catch {
                firstError = firstError ?? error
            }
        }
        if let firstError { onError(firstError) }
    }
}
