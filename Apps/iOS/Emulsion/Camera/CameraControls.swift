import EmulsionKit
import EmulsionUI
import SwiftUI

struct CameraControls: View {
    let model: CameraModel
    let axis: Axis
    @Binding var showsLibrary: Bool
    let transition: Namespace.ID
    let isShowingRecipes: Bool
    let toggleRecipes: (() -> Void)?

    @Environment(PhotoStore.self) private var store

    var body: some View {
        controls
            .dynamicTypeSize(...FilmLabLayout.largestCameraTextSize)
    }

    @ViewBuilder private var controls: some View {
        if axis == .vertical {
            VStack(spacing: FilmLabLayout.gap) {
                shutter
                Spacer(minLength: 0)
                HStack(spacing: FilmLabLayout.compact) {
                    library
                    recipe
                }
            }
        } else {
            HStack {
                library.frame(maxWidth: .infinity, alignment: .leading)
                shutter
                recipe.frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }

    private var shutter: some View {
        ShutterButton(isEnabled: model.acceptsShutter) {
            Task { await model.capture() }
        }
    }

    private var recipe: some View {
        RecipeButton(recipe: model.recipe, isShowingRecipes: isShowingRecipes, toggle: toggleRecipes)
            .disabled(toggleRecipes != nil && !hasRoomForRecipes)
    }

    /// The recipes open over the viewfinder, which a message covers or replaces when the camera can't show a picture.
    private var hasRoomForRecipes: Bool {
        switch model.status {
        case .unauthorized, .restricted, .unavailable: false
        case .idle, .starting, .running, .interrupted: model.visibleInterruption == nil
        }
    }

    private var library: some View {
        LibraryButton(photo: store.photos.first, savingCount: model.unsavedPhotoCount, transition: transition) { showsLibrary = true }
    }
}
