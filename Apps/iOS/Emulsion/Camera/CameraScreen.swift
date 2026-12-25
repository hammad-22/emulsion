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
            }
        }
        // Presenting from here while the library covers the camera would dismiss the cover. The camera's own alert goes
        // first: a second one at once might never show, leaving its error set and the hardware shutter off.
        .background {
            if !showsLibrary && model?.error == nil { Color.clear.libraryErrorAlert(store) }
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
        .task(id: isLive) {
            if isLive { await model?.start() } else { await model?.stop() }
        }
        .fullScreenCover(isPresented: $showsLibrary) {
            LibraryScreen()
                .libraryErrorAlert(store)
                .navigationTransition(.zoom(sourceID: LibraryButton.transitionID, in: libraryTransition))
        }
    }

    private var isLive: Bool { model != nil && scenePhase == .active && !showsLibrary }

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
