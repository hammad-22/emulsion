import EmulsionKit
import Foundation

#if DEBUG && targetEnvironment(simulator)
    /// A camera state the Simulator can't produce, shown with `-camera-scenario <name>`.
    enum CameraScenario: String {
        case denied, restricted, failed
        /// `failed`, on a camera that takes longer to start than `eventDelay`, as on a busy Mac.
        case slowFailed = "slow-failed"
        case inUse = "in-use"
        case multitasking, overheated, critical
        /// An open iPhone Duo: turned around with the app on its outer display, or showing the outer-display preview.
        case turnedAround = "turned-around"
        case outerDisplay = "outer-display"
        /// Photos that take seconds to process, so the count of those still saving shows (MOV-245).
        case slowPhotos = "slow-photos"
        /// Photos that fail seconds after the press, when the library may be open.
        case failingPhotos = "failing-photos"
        /// A Pro iPhone's five zoom stops.
        case nativeZoom = "native-zoom"

        static var launched: CameraScenario? {
            UserDefaults.standard.string(forKey: LaunchArgument.cameraScenario).flatMap(CameraScenario.init)
        }

        private static let eventDelay = Duration.seconds(2)
        private static let slowStart = Duration.seconds(3)

        func delayStart() async {
            if self == .slowFailed { try? await Task.sleep(for: Self.slowStart) }
        }

        func makeSource() -> MockCameraSource {
            if let startError { return MockCameraSource(failingStartWith: startError) }
            return switch self {
            case .nativeZoom: .withNativeZoom()
            case .slowPhotos: .withSlowProcessing()
            case .failingPhotos: .withSlowFailures()
            default: MockCameraSource()
            }
        }

        /// Counts `eventDelay` from the camera running, not from launch: the model ignores a failure before that (MOV-225).
        @MainActor
        func sendEvent(from source: any CameraSource, to model: CameraModel) {
            guard let event, let source = source as? MockCameraSource else { return }
            Task {
                await Self.waitUntilRunning(model)
                try? await Task.sleep(for: Self.eventDelay)
                // Leaving the camera or the app meanwhile stops it.
                await Self.waitUntilRunning(model)
                await source.emit(event)
            }
        }

        @MainActor
        private static func waitUntilRunning(_ model: CameraModel) async {
            for await isRunning in Observations({ model.status == .running }) where isRunning { break }
        }

        var directions: CameraDirections? { self == .turnedAround ? MockCameraSource.turnedAround : nil }

        private var startError: CameraError? {
            switch self {
            case .denied: .notAuthorized
            case .restricted: .restricted
            default: nil
            }
        }

        private var event: CameraEvent? {
            switch self {
            case .failed, .slowFailed: .failed
            case .inUse: .interrupted(.inUseByAnotherApp)
            case .multitasking: .interrupted(.multipleForegroundApps)
            case .overheated: .interrupted(.systemPressure)
            case .critical: .pressure(.critical)
            default: nil
            }
        }
    }
#endif
