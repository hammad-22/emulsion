import EmulsionCore
import EmulsionKit
import EmulsionUI
import SwiftUI

struct CameraContent: View {
    @Bindable var model: CameraModel
    @Binding var showsLibrary: Bool
    let transition: Namespace.ID

    @Environment(RecipeStore.self) private var savedLooks
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var showsRecipes = false
    @State private var activeExposureControl: ExposureControl?

    private let verticalRecipeWidth: CGFloat = 144

    var body: some View {
        CameraExposureControls(
            model: model, activeControl: $activeExposureControl, isWide: isWide, usesVerticalControls: alwaysShowsRecipes
        ) {
            if alwaysShowsRecipes {
                HStack(spacing: FilmLabLayout.compact) {
                    viewfinder
                    recipeStrip(axis: .vertical)
                        .frame(width: verticalRecipeWidth)
                        .padding(.vertical, FilmLabLayout.inset)
                }
            } else {
                viewfinder
            }
        } captureControls: {
            controls(axis: isWide ? .vertical : .horizontal)
        } railZoom: {
            zoomPicker
                .opacity(showsOverlayRecipes ? 0 : 1)
                .allowsHitTesting(!showsOverlayRecipes)
                .accessibilityHidden(showsOverlayRecipes)
        }
        .padding(.bottom, isWide ? FilmLabLayout.hairline : 0)
        .onChange(of: activeExposureControl) { _, control in
            if control != nil { showsRecipes = false }
        }
        .alert(Text(model.error?.localizedDescription ?? ""), isPresented: Binding(isPresenting: $model.error)) {}
    }

    @ViewBuilder private var viewfinder: some View {
        switch model.status {
        case .unauthorized:
            CameraUnavailableView(reason: .denied)
        case .restricted:
            CameraUnavailableView(reason: .restricted)
        case .unavailable:
            CameraUnavailableView(reason: .unavailable { Task { await model.start() } })
        case .idle, .starting, .running, .interrupted:
            ViewfinderView(model: model, dismissOverlay: showsOverlayRecipes ? { setRecipesVisible(false) } : nil) {
                Group {
                    if showsOverlayRecipes {
                        recipeStrip(axis: .horizontal)
                            .padding(.horizontal, FilmLabLayout.inset)
                            .transition(.opacity)
                    } else if !isWide {
                        zoomPicker.transition(.opacity)
                    }
                }
                .padding(.bottom, FilmLabLayout.gap)
            }
        }
    }

    @ViewBuilder private var zoomPicker: some View {
        if let capabilities = model.capabilities, capabilities.lenses.count > 1 {
            LensPicker(capabilities: capabilities, axis: alwaysShowsRecipes ? .vertical : .horizontal) { option in
                await model.select(option.lens, zoomFactor: option.zoomFactor)
            }
            .disabled(!model.acceptsInput)
            .dynamicTypeSize(...FilmLabLayout.largestCameraTextSize)
        }
    }

    private func recipeStrip(axis: Axis) -> some View {
        RecipeStrip(model: model, recipes: CuratedLooks.recipes + savedLooks.recipes, selection: model.recipe, axis: axis) {
            model.recipe = $0
        }
    }

    private func controls(axis: Axis) -> some View {
        let toggle: (() -> Void)? = alwaysShowsRecipes ? nil : { toggleRecipes() }
        return CameraControls(
            model: model, axis: axis, showsLibrary: $showsLibrary, transition: transition,
            isShowingRecipes: showsRecipes || alwaysShowsRecipes, toggleRecipes: toggle)
    }

    private func toggleRecipes() { setRecipesVisible(!showsRecipes) }

    private func setRecipesVisible(_ isVisible: Bool) {
        withAnimation(FilmLabLayout.cameraControlFade) { showsRecipes = isVisible }
    }

    private var showsOverlayRecipes: Bool { showsRecipes && !alwaysShowsRecipes && activeExposureControl == nil }

    private var isWide: Bool { horizontalSizeClass == .regular || verticalSizeClass == .compact }
    private var alwaysShowsRecipes: Bool { horizontalSizeClass == .regular && verticalSizeClass == .regular }
}
