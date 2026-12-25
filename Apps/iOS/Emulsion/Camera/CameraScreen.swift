import EmulsionKit
import EmulsionUI
import LockedCameraCapture
import SwiftUI

struct CameraScreen: View {
    @Environment(PhotoStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(CameraLaunch.self) private var launch
    @Environment(\.scenePhase) private var scenePhase
    @State private var model: CameraModel?
    @State private var showsLibrary = false
    /// Opened in the editor when the library appears; nil shows the grid.
    @State private var libraryPhotoID: PhotoRecord.ID?
    @Namespace private var libraryTransition

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let model {
                CameraContent(
                    model: model, transition: libraryTransition, openLibrary: { showLibrary() },
                    openLatestPhoto: { showLibrary(editing: (model.lastCapture ?? store.photos.first)?.id) }
                )
                .allowsHitTesting(!showsLibrary)
                .accessibilityHidden(showsLibrary)
            }
        }
        // Presenting from here while the library covers the camera would dismiss the cover.
        .background {
            if !showsLibrary { Color.clear.libraryErrorAlert(store) }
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
            LibraryScreen(editing: libraryPhotoID)
                .libraryErrorAlert(store)
                .navigationTransition(.zoom(sourceID: LibraryButton.transitionID, in: libraryTransition))
        }
        .onChange(of: launch.requestCount) { showsLibrary = false }
        .onContinueUserActivity(NSUserActivityTypeLockedCameraCapture) { _ in
            if !showsLibrary { showLibrary() }
        }
    }

    private func showLibrary(editing photoID: PhotoRecord.ID? = nil) {
        libraryPhotoID = photoID
        showsLibrary = true
    }

    private var isLive: Bool { model != nil && scenePhase == .active && !showsLibrary }

    static func makeSource() -> any CameraSource {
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
