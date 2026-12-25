import EmulsionKit
import EmulsionUI
import SwiftUI

struct CameraControls: View {
    let model: CameraModel
    let axis: Axis
    let transition: Namespace.ID
    let openLibrary: () -> Void
    let isShowingRecipes: Bool
    let toggleRecipes: (() -> Void)?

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
        ShutterButton(isEnabled: model.acceptsInput) {
            Task { await model.capture() }
        }
    }

    private var recipe: some View {
        RecipeButton(recipe: model.recipe, isShowingRecipes: isShowingRecipes, toggle: toggleRecipes)
            // The recipes would open behind the pause message.
            .disabled(toggleRecipes != nil && model.visibleInterruption != nil)
    }

    private var library: some View {
        LibraryButton(photo: model.latestPhoto, transition: transition, action: openLibrary)
    }
}
