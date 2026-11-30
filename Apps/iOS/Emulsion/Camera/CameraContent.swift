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
                VStack(spacing: FilmLabLayout.gap) {
                    CaptureFormatBar(model: model)
                        .padding(.top, FilmLabLayout.compact)
                    stage
                }
            }
        }
        .alert(Text(model.error?.localizedDescription ?? ""), isPresented: Binding(isPresenting: $model.error)) {}
    }

    private var stage: some View {
        CameraExposureControls(model: model, activeControl: $activeExposureControl) {
            VStack(spacing: FilmLabLayout.gap) {
                viewfinder
                if showsRecipes || alwaysShowsRecipes {
                    recipeStrip
                        .padding(.horizontal, FilmLabLayout.inset)
                        .transition(.opacity)
                }
                if !isWide { controls(axis: .horizontal).padding(.horizontal, FilmLabLayout.inset) }
            }
        }
        .padding(.bottom, FilmLabLayout.compact)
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
                if !isWide { viewfinderZoom }
            }
        }
    }

    @ViewBuilder private var viewfinderZoom: some View {
        if let capabilities = model.capabilities, capabilities.lenses.count > 1 {
            LensPicker(capabilities: capabilities) { option in
                Task { await model.select(option.lens, zoomFactor: option.zoomFactor) }
            }
            .disabled(!model.acceptsInput)
            .dynamicTypeSize(...FilmLabLayout.largestCameraTextSize)
            .padding(.bottom, FilmLabLayout.gap)
        }
    }

    private var recipeStrip: some View {
        RecipeStrip(recipes: CuratedLooks.recipes + savedLooks.recipes, selection: model.recipe) { model.recipe = $0 }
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
