#if LAB
    import EmulsionKit
    import EmulsionLab
    import SwiftUI

    extension View {
        /// The lab build's app-wide objects (MOV-189): the sidecar of lab data per photo and the measurements, in the
        /// environment for the lab's screens; seeds the lab's provisional look into the app's own recipes once. The
        /// app's single `#if LAB` line.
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
                .task { seedProvisionalLooks() }
                .onChange(of: store.photos.map(\.id)) { old, new in
                    for deleted in Set(old).subtracting(new) { sidecar.remove(deleted) }
                }
        }

        /// Adds the lab-only looks the app's recipes lack, by name, so the existing Looks picker and recipe strip list
        /// them. Curated looks are already there.
        private func seedProvisionalLooks() {
            for look in LabLooks.recipes where LabLooks.isProvisional(look) && !recipes.recipes.contains(where: { $0.name == look.name }) {
                _ = try? recipes.save(name: look.name, adjustments: look.adjustments)
            }
        }
    }
#endif
