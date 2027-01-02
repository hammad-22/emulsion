import AVKit
import EmulsionCore
import EmulsionKit
import EmulsionUI
import SwiftUI

struct CameraContent: View {
    let model: CameraModel
    @Binding var showsLibrary: Bool
    let holdsAlerts: Bool
    let showsErrorAlert: Bool
    let transition: Namespace.ID

    @Environment(PhotoStore.self) private var store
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
                } recipes: {
                    recipeStrip(axis: .vertical)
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
        .onCameraCaptureEvent(isEnabled: usesHardwareShutter) { event in
            if event.phase == .ended { Task { await model.pressHardwareShutter() } }
        }
        .sensoryFeedback(.impact(flexibility: .rigid), trigger: model.captureCount)
        .modifier(CameraAlerts(model: model, store: store, isOnHold: holdsAlerts))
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

    private func recipeStrip(axis: Axis) -> some View {
        RecipeStrip(
            model: model, recipes: CuratedLooks.recipes + savedLooks.recipes, selection: model.recipe, axis: axis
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

    private var usesHardwareShutter: Bool {
        model.handlesHardwareShutter && store.lastError == nil && !showsLibrary && !showsErrorAlert
    }

    // The cover display's side safe area belongs to the system status and camera area.
    private var usesFoldedControls: Bool { !isWide && hasSideSafeArea }

    private var isWide: Bool { horizontalSizeClass == .regular || verticalSizeClass == .compact }
    private var alwaysShowsRecipes: Bool { horizontalSizeClass == .regular && verticalSizeClass == .regular }
}

/// Partly open, an iPhone Duo folds between the two, or after both where large text leaves the recipes too little room.
private struct ViewfinderBesideRecipes<Viewfinder: View, Recipes: View>: View {
    let recipeWidth: CGFloat
    @ViewBuilder let viewfinder: Viewfinder
    @ViewBuilder let recipes: Recipes

    /// Leaves a swatch 88 of its default 92 points inside the strip's padding.
    private static var minimumRecipeWidth: CGFloat { 104 }

    var body: some View {
        GeometryReader { geometry in
            let split = split(of: geometry.size.width, fold: geometry.activeFold(along: .vertical))
            HStack(spacing: split.spacing) {
                viewfinder.frame(width: split.viewfinderWidth)
                recipes.frame(width: split.recipeWidth)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func split(of width: CGFloat, fold: CGRect?) -> (viewfinderWidth: CGFloat?, spacing: CGFloat, recipeWidth: CGFloat) {
        let spacing = FilmLabLayout.compact
        guard let fold, fold.minX > recipeWidth + spacing else { return (nil, spacing, recipeWidth) }
        let widthAfterFold = width - fold.maxX
        guard widthAfterFold >= Self.minimumRecipeWidth else { return (fold.minX - spacing - recipeWidth, spacing, recipeWidth) }
        return (fold.minX, fold.width, min(recipeWidth, widthAfterFold))
    }
}

/// The camera's and the library's errors, one at a time: iOS drops an alert asked for while another shows, which would leave
/// its error set and the hardware shutter off.
private struct CameraAlerts: ViewModifier {
    let model: CameraModel
    let store: PhotoStore
    let isOnHold: Bool
    @State private var shownError: CameraError?

    func body(content: Content) -> some View {
        content
            .alert(Text(shownError?.localizedDescription ?? ""), isPresented: Binding(isPresenting: $shownError)) {}
            .onChange(of: nextError, initial: true) { _, error in
                if let error { shownError = error }
            }
            .onChange(of: shownError) { dismissed, error in
                // A newer error, set while this one or a library alert was up, still has to show.
                if error == nil && model.error == dismissed { model.error = nil }
            }
            .background {
                // Presenting from here while the library covers the camera would dismiss the cover.
                if !isOnHold && shownError == nil { Color.clear.libraryErrorAlert(store) }
            }
    }

    /// A photo can fail to save once the library is open; the camera says so when it is back.
    private var nextError: CameraError? { store.lastError == nil && !isOnHold ? model.error : nil }
}
