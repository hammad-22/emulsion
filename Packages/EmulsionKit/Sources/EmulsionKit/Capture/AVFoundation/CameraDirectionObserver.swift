// Xcode 26 CI uses Swift 6.3 and an SDK without the iOS 27.1 camera directions.
#if os(iOS) && compiler(>=6.4)
    import AVFoundation
    import AVKit
    import UIKit

    /// Reports which way the cameras point, seen from `view`, for as long as it is kept.
    @available(iOS 27.1, *)
    @MainActor
    public final class CameraDirectionObserver {
        private let coordinator: AVCaptureDeviceDirectionCoordinator

        public init(view: UIView, onChange: @escaping @MainActor (CameraDirections) -> Void) {
            coordinator = AVCaptureDeviceDirectionCoordinator(
                view: view, deviceTypes: AVCaptureDevice.DeviceType.rearLenses + AVCaptureDevice.DeviceType.foldingFrontCameras
            ) { map in
                let directions = CameraDirections(
                    toward: Set(map.forwardFacingDeviceDescriptors.map(CameraIdentity.init)),
                    away: Set(map.backwardFacingDeviceDescriptors.map(CameraIdentity.init)))
                // The header promises the main queue.
                MainActor.assumeIsolated { onChange(directions) }
            }
        }
    }

    extension CameraIdentity {
        @available(iOS 27.1, *)
        fileprivate init(_ descriptor: AVCaptureDeviceDescriptor) {
            self.init(id: descriptor.uniqueID, isFront: descriptor.position == .front)
        }
    }
#endif
