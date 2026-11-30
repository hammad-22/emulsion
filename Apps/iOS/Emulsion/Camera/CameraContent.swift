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
    @State private var exposureHeaderBottom: CGFloat = 0
    @Namespace private var cameraCoordinates

    var body: some View {
        ZStack {
            viewfinder
                .padding(.top, exposureHeaderBottom > 0 ? exposureHeaderBottom + FilmLabLayout.compact : 0)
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
        .coordinateSpace(name: cameraCoordinates)
        .alert(Text(model.error?.localizedDescription ?? ""), isPresented: Binding(isPresenting: $model.error)) {}
    }

    private var stage: some View {
        VStack(spacing: FilmLabLayout.gap) {
            CameraExposureControls(
                model: model, activeControl: $activeExposureControl, headerBottom: $exposureHeaderBottom,
                coordinateSpace: cameraCoordinates
            ) {
                VStack(spacing: FilmLabLayout.gap) {
                    Spacer(minLength: 0)
                    viewfinderControls(showingRecipes: showsRecipes && !alwaysShowsRecipes)
                    if !isWide { controls(axis: .horizontal) }
                }
            }
            if alwaysShowsRecipes { recipeStrip }
        }
        .padding(.horizontal, FilmLabLayout.inset)
        .padding(.vertical, isWide ? FilmLabLayout.inset : FilmLabLayout.compact)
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
            ViewfinderView(model: model)
        }
    }

    private func viewfinderControls(showingRecipes: Bool) -> some View {
        VStack(spacing: FilmLabLayout.compact) {
            if showingRecipes {
                recipeStrip
                    .transition(.opacity)
            }
            if !isWide, let capabilities = model.capabilities, capabilities.lenses.count > 1 {
                LensPicker(capabilities: capabilities) { option in
                    Task { await model.select(option.lens, zoomFactor: option.zoomFactor) }
                }
                .disabled(!model.acceptsInput)
                .dynamicTypeSize(...FilmLabLayout.largestCameraTextSize)
            }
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
