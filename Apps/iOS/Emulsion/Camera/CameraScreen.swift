import EmulsionKit
import EmulsionUI
import SwiftUI

struct CameraScreen: View {
    @Environment(PhotoStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(\.scenePhase) private var scenePhase
    @State private var model: CameraModel?
    @State private var showsLibrary = false
    @Namespace private var libraryTransition

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let model {
                CameraContent(model: model, showsLibrary: $showsLibrary, transition: libraryTransition)
                    .allowsHitTesting(!showsLibrary)
                    .accessibilityHidden(showsLibrary)
                    .outerDisplayPreview(of: model)
            }
        }
        // Presenting from here while the library covers the camera would dismiss the cover.
        .background {
            if !showsLibrary {
                Color.clear.libraryErrorAlert(store)
                autoSaveErrorAlert
            }
        }
        .environment(\.colorScheme, .dark)
        .tint(.white)
        #if LAB
            .labCamera(model)
        #endif
        .task {
            guard model == nil else { return }
            let camera = CameraModel(source: Self.makeSource(), store: store, settings: settings)
            #if DEBUG
                camera.recordsViewfinderTiming = ViewfinderTimingOverlay.isEnabled
            #endif
            model = camera
        }
        .onChange(of: canDevelop, initial: true) { _, canDevelop in
            if canDevelop { model?.autoSaver.resume() } else { model?.autoSaver.pause() }
        }
        .task(id: isLive) {
            if isLive { await model?.start() } else { await model?.stop() }
        }
        .fullScreenCover(isPresented: $showsLibrary) {
            LibraryScreen()
                .libraryErrorAlert(store)
                .background { autoSaveErrorAlert }
                .navigationTransition(.zoom(sourceID: LibraryButton.transitionID, in: libraryTransition))
        }
    }

    /// iOS refuses GPU work in the background.
    private var canDevelop: Bool { model != nil && scenePhase != .background }
    private var isLive: Bool { model != nil && scenePhase == .active && !showsLibrary }

    /// Waits for the other errors: iOS drops an alert asked for while another shows.
    @ViewBuilder private var autoSaveErrorAlert: some View {
        if let model, model.error == nil, store.lastError == nil {
            @Bindable var saver = model.autoSaver
            Color.clear.alert(saver.errorMessage ?? "", isPresented: Binding(isPresenting: $saver.errorMessage)) {}
        }
    }

    private static func makeSource() -> any CameraSource {
        #if targetEnvironment(simulator)
            #if DEBUG
                if let scenario = CameraScenario.launched { return scenario.makeSource() }
            #endif
            return MockCameraSource()
        #else
            AVCameraSource()
        #endif
    }
}
