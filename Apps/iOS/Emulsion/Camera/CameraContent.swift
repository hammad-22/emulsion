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

    var body: some View {
        Group {
            if isWide {
                HStack(spacing: FilmLabLayout.inset) {
                    stage
                    controls(axis: .vertical)
                        .padding(.vertical, FilmLabLayout.inset)
                        .padding(.trailing, FilmLabLayout.inset)
                }
            } else {
                stage
            }
        }
        .alert(Text(model.error?.localizedDescription ?? ""), isPresented: Binding(isPresenting: $model.error)) {}
    }

    private var stage: some View {
        CameraExposureControls(model: model, activeControl: $activeExposureControl, showsCaptureFormat: !isWide) {
            VStack(spacing: FilmLabLayout.compact) {
                viewfinder
                if alwaysShowsRecipes {
                    recipeStrip
                        .padding(.horizontal, FilmLabLayout.inset)
                }
                if !isWide { controls(axis: .horizontal).padding(.horizontal, FilmLabLayout.inset) }
            }
        }
        .padding(.bottom, FilmLabLayout.hairline)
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
            ViewfinderView(model: model) {
                VStack(spacing: FilmLabLayout.compact) {
                    if showsRecipes && !alwaysShowsRecipes {
                        recipeStrip
                            .padding(.horizontal, FilmLabLayout.inset)
                            .transition(.opacity)
                    }
                    if !isWide { viewfinderZoom }
                }
                .padding(.bottom, FilmLabLayout.gap)
            }
        }
    }

    @ViewBuilder private var viewfinderZoom: some View {
        if let capabilities = model.capabilities, capabilities.lenses.count > 1 {
            LensPicker(capabilities: capabilities) { option in
                await model.select(option.lens, zoomFactor: option.zoomFactor)
            }
            .disabled(!model.acceptsInput)
            .dynamicTypeSize(...FilmLabLayout.largestCameraTextSize)
        }
    }

    private var recipeStrip: some View {
        RecipeStrip(model: model, recipes: CuratedLooks.recipes + savedLooks.recipes, selection: model.recipe) { model.recipe = $0 }
    }

    private func controls(axis: Axis) -> some View {
        let toggle: (() -> Void)? = alwaysShowsRecipes ? nil : { toggleRecipes() }
        return CameraControls(
            model: model, axis: axis, showsLibrary: $showsLibrary, transition: transition,
            isShowingRecipes: showsRecipes || alwaysShowsRecipes, toggleRecipes: toggle)
    }

    private func toggleRecipes() {
        withAnimation(FilmLabLayout.cameraControlFade) { showsRecipes.toggle() }
    }

    private var isWide: Bool { horizontalSizeClass == .regular || verticalSizeClass == .compact }
    private var alwaysShowsRecipes: Bool { horizontalSizeClass == .regular && verticalSizeClass == .regular }
}
