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
    @State private var hasSideSafeArea = false
    @State private var activeExposureControl: ExposureControl?

    private let verticalRecipeWidth: CGFloat = 144
    private let foldedRecipeHeight: CGFloat = 360

    var body: some View {
        CameraExposureControls(
            model: model, activeControl: $activeExposureControl, isWide: isWide, usesVerticalControls: alwaysShowsRecipes,
            usesCompactVerticalRuler: usesFoldedControls
        ) {
            if alwaysShowsRecipes {
                ViewfinderBesideRecipes(recipeWidth: verticalRecipeWidth) {
                    viewfinder
                } recipes: { width in
                    recipeStrip(axis: .vertical, maximumChipWidth: width - 2 * FilmLabLayout.compact)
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
        .onGeometryChange(for: Bool.self) { geometry in
            geometry.safeAreaInsets.leading > 0 || geometry.safeAreaInsets.trailing > 0
        } action: {
            hasSideSafeArea = $0
        }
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
                        if usesFoldedControls {
                            recipeStrip(axis: .vertical)
                                .frame(width: verticalRecipeWidth, height: foldedRecipeHeight)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                                .padding(.horizontal, FilmLabLayout.inset)
                                .transition(.opacity)
                        } else {
                            recipeStrip(axis: .horizontal)
                                .padding(.horizontal, FilmLabLayout.inset)
                                .transition(.opacity)
                        }
                    } else if !isWide {
                        zoomAndDirection
                            .padding(.horizontal, FilmLabLayout.inset)
                            .transition(.opacity)
                    }
                }
                .padding(.bottom, FilmLabLayout.gap)
            }
        }
    }

    /// Over the picture, as the header has no room for the direction controls on a folded Duo without shrinking it.
    private var zoomAndDirection: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .bottom, spacing: 0) {
                // Balances the trailing controls, so the zoom stays centered.
                if !usesFoldedControls { directionControls.hidden() }
                zoomPicker.frame(maxWidth: .infinity, alignment: usesFoldedControls ? .leading : .center)
                Spacer(minLength: 0)
                directionControls
            }
            VStack(alignment: .trailing, spacing: 0) {
                directionControls
                zoomPicker.frame(maxWidth: .infinity)
            }
        }
    }

    private var directionControls: some View {
        CameraDirectionControls(model: model)
            .shadow(color: .black, radius: LensPicker.labelShadowRadius)
    }

    @ViewBuilder private var zoomPicker: some View {
        if let capabilities = model.capabilities, capabilities.lenses.count > 1 {
            LensPicker(capabilities: capabilities, axis: alwaysShowsRecipes || usesFoldedControls ? .vertical : .horizontal) { option in
                await model.select(option.lens, zoomFactor: option.zoomFactor)
            }
            .disabled(!model.acceptsInput)
            .dynamicTypeSize(...FilmLabLayout.largestCameraTextSize)
        }
    }

    private func recipeStrip(axis: Axis, maximumChipWidth: CGFloat = RecipeStrip.preferredMaximumChipWidth) -> some View {
        RecipeStrip(
            model: model, recipes: CuratedLooks.recipes + savedLooks.recipes, selection: model.recipe, axis: axis,
            maximumChipWidth: maximumChipWidth
        ) {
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

    // The cover display's side safe area belongs to the system status and camera area.
    private var usesFoldedControls: Bool { !isWide && hasSideSafeArea }

    private var isWide: Bool { horizontalSizeClass == .regular || verticalSizeClass == .compact }
    private var alwaysShowsRecipes: Bool { horizontalSizeClass == .regular && verticalSizeClass == .regular }
}

/// Partly open, an iPhone Duo folds between the two, or after both where large text leaves the recipes too little room.
private struct ViewfinderBesideRecipes<Viewfinder: View, Recipes: View>: View {
    let recipeWidth: CGFloat
    @ViewBuilder let viewfinder: Viewfinder
    @ViewBuilder let recipes: (_ width: CGFloat) -> Recipes

    /// Fits a recipe swatch at the default text size.
    private static var minimumRecipeWidth: CGFloat { 104 }

    private struct Widths {
        var viewfinder: CGFloat?
        var spacing = FilmLabLayout.compact
        var recipes: CGFloat
    }

    var body: some View {
        GeometryReader { geometry in
            let widths = widths(in: geometry.size.width, fold: geometry.activeFold(along: .vertical))
            HStack(spacing: widths.spacing) {
                viewfinder.frame(width: widths.viewfinder)
                recipes(widths.recipes).frame(width: widths.recipes)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func widths(in width: CGFloat, fold: CGRect?) -> Widths {
        guard let fold, fold.minX > recipeWidth + FilmLabLayout.compact, fold.minX < width else { return Widths(recipes: recipeWidth) }
        let afterFold = width - fold.maxX
        guard afterFold >= Self.minimumRecipeWidth else {
            return Widths(viewfinder: fold.minX - FilmLabLayout.compact - recipeWidth, recipes: recipeWidth)
        }
        return Widths(viewfinder: fold.minX, spacing: fold.width, recipes: min(recipeWidth, afterFold))
    }
}
