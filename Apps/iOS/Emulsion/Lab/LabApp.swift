#if LAB
    import EmulsionKit
    import EmulsionLab
    import SwiftUI

    extension View {
        func labApp(store: PhotoStore, recipes: RecipeStore) -> some View {
            modifier(LabApp(store: store, recipes: recipes))
        }
    }

    private struct LabApp: ViewModifier {
        let store: PhotoStore
        let recipes: RecipeStore

        @State private var sidecar: LabSidecarStore
        @State private var measurements: LabMeasurements

        init(store: PhotoStore, recipes: RecipeStore) {
            self.store = store
            self.recipes = recipes
            _sidecar = State(initialValue: LabSidecarStore(library: store))
            _measurements = State(initialValue: LabMeasurements(log: LabMeasurementLog(library: store)))
        }

        func body(content: Content) -> some View {
            content
                .environment(sidecar)
                .environment(measurements)
                .task { LabLooks.offerProvisionalLooks(in: recipes) }
                .onChange(of: store.photos.map(\.id), initial: true) { _, ids in sidecar.prune(keeping: ids) }
        }
    }
#endif
