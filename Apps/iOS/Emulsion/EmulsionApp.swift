import EmulsionKit
import EmulsionUI
import SwiftUI

@main
struct EmulsionApp: App {
    @State private var store = PhotoStore()
    @State private var recipes = RecipeStore()
    @State private var settings = AppSettings()
    #if DEBUG
        @State private var importError: String?
        @State private var showsErrorAlert = false
    #endif

    var body: some Scene {
        WindowGroup {
            content
                .environment(store)
                .environment(recipes)
                .environment(settings)
                #if LAB
                    .labApp(store: store, recipes: recipes)
                #endif
        }
    }

    @ViewBuilder private var content: some View {
        #if DEBUG
            if LaunchArgument.isPresent(LaunchArgument.componentGallery) {
                ComponentGallery()
            } else if LaunchArgument.isPresent(LaunchArgument.library) {
                LibraryScreen(importError: $importError)
                    .libraryErrorAlert(store)
                    .importErrorAlert($importError, isShowing: $showsErrorAlert)
                    .task {
                        guard LaunchArgument.isPresent(LaunchArgument.sampleLibrary), store.photos.isEmpty else { return }
                        let sets = LaunchArgument.isPresent(LaunchArgument.sampleGrid) ? 7 : 1
                        for _ in 0..<sets { try? await store.addSamples() }
                    }
                    .task {
                        guard LaunchArgument.isPresent(LaunchArgument.slowImport), store.photos.isEmpty else { return }
                        do {
                            try await store.add(PhotoStore.sampleURLs) { url in
                                try await Task.sleep(for: .seconds(4))
                                return url == PhotoStore.sampleURLs[1] ? Data() : try Data(contentsOf: url)
                            }
                        } catch { importError.append(error) }
                    }
            } else {
                CameraScreen()
            }
        #else
            CameraScreen()
        #endif
    }
}
