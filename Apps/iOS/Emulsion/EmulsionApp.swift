import EmulsionKit
import EmulsionUI
import SwiftUI

@main
struct EmulsionApp: App {
    @State private var store = PhotoStore()
    @State private var recipes = RecipeStore()
    @State private var settings = AppSettings()

    var body: some Scene {
        WindowGroup {
            content
                .environment(store)
                .environment(recipes)
                .environment(settings)
                .lockedCaptures(store: store, settings: settings)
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
                LibraryScreen()
                    .libraryErrorAlert(store)
                    .task {
                        guard LaunchArgument.isPresent(LaunchArgument.sampleLibrary), store.photos.isEmpty else { return }
                        let sets = LaunchArgument.isPresent(LaunchArgument.sampleGrid) ? 7 : 1
                        for _ in 0..<sets { try? await store.addSamples() }
                    }
            } else {
                CameraScreen()
            }
        #else
            CameraScreen()
        #endif
    }
}
