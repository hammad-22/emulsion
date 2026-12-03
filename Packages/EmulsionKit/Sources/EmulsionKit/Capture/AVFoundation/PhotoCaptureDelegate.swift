#if os(iOS)
    import AVFoundation
    import Synchronization

    /// Collects every photo of one capture request (one, or a bracket's frames) until the capture finishes.
    final class PhotoCaptureDelegate: NSObject, AVCapturePhotoCaptureDelegate, Sendable {
        struct Delivered: Sendable {
            /// Nil when that photo failed.
            let data: Data?
            let exposure: CapturedExposure
            /// 1-based position in the request (`AVCapturePhoto.photoCount`).
            let photoCount: Int
            /// Whether the flash fired for it (`AVCaptureResolvedPhotoSettings.isFlashEnabled`).
            let flashFired: Bool
        }

        private struct State {
            var continuation: CheckedContinuation<Result<[Delivered], CameraError>, Never>?
            var photos: [Delivered] = []
        }
        private let state = Mutex(State())

        func deliver(to continuation: CheckedContinuation<Result<[Delivered], CameraError>, Never>) {
            state.withLock { $0.continuation = continuation }
        }

        func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: (any Error)?) {
            let timestamp = photo.timestamp.isValid ? photo.timestamp.seconds : nil
            let delivered = Delivered(
                data: error == nil ? photo.fileDataRepresentation() : nil,
                exposure: CapturedExposure(metadata: photo.metadata, timestampSeconds: timestamp), photoCount: photo.photoCount,
                flashFired: photo.resolvedSettings.isFlashEnabled)
            state.withLock { $0.photos.append(delivered) }
        }

        func photoOutput(
            _ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: (any Error)?
        ) {
            let (continuation, photos) = state.withLock { state in
                defer { state.continuation = nil }
                return (state.continuation, state.photos.sorted { $0.photoCount < $1.photoCount })
            }
            continuation?.resume(returning: photos.isEmpty ? .failure(.captureFailed) : .success(photos))
        }
    }
#endif
