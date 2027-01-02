import EmulsionKit
import EmulsionUI
import SwiftUI

struct CameraScreen: View {
    @Environment(PhotoStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(\.scenePhase) private var scenePhase
    @State private var model: CameraModel?
    @State private var showsLibrary = false
    @State private var openedFileCount = 0
    @State private var openedFileImport: Task<Void, Never>?
    @State private var importError: String?
    @State private var showsErrorAlert = false
    @Namespace private var libraryTransition

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let model {
                CameraContent(
                    model: model, showsLibrary: $showsLibrary, showsErrorAlert: showsErrorAlert, transition: libraryTransition
                )
                .allowsHitTesting(!showsLibrary)
                .accessibilityHidden(showsLibrary)
                .outerDisplayPreview(of: model)
            }
        }
        .autoSaveErrorAlert(model?.autoSaver, isShowing: $showsErrorAlert)
        .importErrorAlert($importError, isShowing: $showsErrorAlert)
        #if DEBUG
            .reservedRegionOutlines()
        #endif
        .environment(\.colorScheme, .dark)
        .tint(.white)
        #if LAB
            .labCamera(model)
        #endif
        .task {
            guard model == nil else { return }
            let source = Self.makeSource()
            let camera = CameraModel(source: source, store: store, settings: settings)
            #if DEBUG
                camera.recordsViewfinderTiming = ViewfinderTimingOverlay.isEnabled
                #if targetEnvironment(simulator)
                    CameraScenario.launched?.sendEvent(from: source, to: camera)
                #endif
            #endif
            model = camera
            #if DEBUG
                guard LaunchArgument.isPresent(LaunchArgument.autoSaveError) else { return }
                try? await Task.sleep(for: .seconds(15))
                camera.autoSaver.error = .notSaved
                guard LaunchArgument.isPresent(LaunchArgument.thenCameraError) else { return }
                try? await Task.sleep(for: .seconds(2))
                camera.error = .captureFailed
            #endif
        }
        .onChange(of: canDevelop, initial: true) { _, canDevelop in
            if canDevelop { model?.autoSaver.resume() } else { model?.autoSaver.pause() }
        }
        .task(id: isLive) {
            #if DEBUG && targetEnvironment(simulator)
                if isLive { await CameraScenario.launched?.delayStart() }
                guard !Task.isCancelled else { return }
            #endif
            if isLive { await model?.start() } else { await model?.stop() }
        }
        .onOpenURL { url in
            guard url.isFileURL else { return }
            openedFileCount += 1
            // iOS drops a screen asked for while an alert shows, which would leave the camera paused behind nothing.
            if model?.error == nil && store.lastError == nil { showsLibrary = true }
            importOpenedFile(url)
        }
        .fullScreenCover(isPresented: $showsLibrary) {
            LibraryScreen(openedFileCount: openedFileCount, importError: $importError)
                .libraryErrorAlert(store)
                .navigationTransition(.zoom(sourceID: LibraryButton.transitionID, in: libraryTransition))
        }
    }

    /// One at a time: iOS passes each opened file separately, and several RAW files at once would fill memory.
    private func importOpenedFile(_ url: URL) {
        openedFileImport = Task { [previous = openedFileImport] in
            await previous?.value
            do { try await store.add(contentsOf: [url]) } catch { importError.append(error) }
        }
    }

    /// iOS refuses GPU work in the background.
    private var canDevelop: Bool { model != nil && scenePhase != .background }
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
