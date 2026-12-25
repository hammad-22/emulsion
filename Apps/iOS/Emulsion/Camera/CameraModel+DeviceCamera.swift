import EmulsionKit

extension CameraModel {
    /// The iPhone's camera, or a stand-in in the Simulator.
    convenience init(store: PhotoStore, settings: AppSettings) {
        self.init(source: Self.deviceCamera(), store: store, settings: settings)
    }

    private static func deviceCamera() -> any CameraSource {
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
