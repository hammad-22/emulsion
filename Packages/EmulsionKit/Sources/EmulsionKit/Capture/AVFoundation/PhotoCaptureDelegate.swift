#if os(iOS)
    import AVFoundation
    import Synchronization

    /// Collects every photo of one capture request (one, or a bracket's frames) until the capture finishes.
    final class PhotoCaptureDelegate: NSObject, AVCapturePhotoCaptureDelegate, Sendable {
        /// What the camera delivered, read in its callback since `AVCapturePhoto` isn't `Sendable`.
        struct Delivery: Sendable {
            /// Nil when that photo failed.
            let data: Data?
            /// Read from the RAW pixel buffer's format; nil if there is none or it is neither ProRAW nor Bayer.
            let format: RAWFormat?
            let rawPixelSize: (width: Int, height: Int)?
            /// Whether the flash fired for it (`AVCaptureResolvedPhotoSettings.isFlashEnabled`).
            let flashFired: Bool
            let exposure: ExposureMetadata
            /// The Exif exposure on the capture clock, as dark frames are measured with it (MOV-158).
            let measuredExposure: CapturedExposure
            /// 1-based position in the request (`AVCapturePhoto.photoCount`).
            let photoCount: Int
            let timestampSeconds: Double?
            let capturedAt: Date
        }

        private struct State {
            var continuation: CheckedContinuation<Result<[Delivery], CameraError>, Never>?
            var photos: [Delivery] = []
            var takenAt: Date?
        }
        private let state = Mutex(State())
        /// Finishes once the camera has taken the photo, before it is processed.
        let exposed: AsyncStream<Void>
        private let exposure: AsyncStream<Void>.Continuation

        override init() {
            (exposed, exposure) = AsyncStream.makeStream(of: Void.self)
        }

        func deliver(to continuation: CheckedContinuation<Result<[Delivery], CameraError>, Never>) {
            state.withLock { $0.continuation = continuation }
        }

        func photoOutput(_ output: AVCapturePhotoOutput, didCapturePhotoFor resolvedSettings: AVCaptureResolvedPhotoSettings) {
            state.withLock { $0.takenAt = .now }
            exposure.finish()
        }

        func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: (any Error)?) {
            // Processing can take seconds.
            let takenAt = state.withLock(\.takenAt) ?? .now
            let delivery = Self.delivery(of: photo, data: error == nil ? photo.fileDataRepresentation() : nil, takenAt: takenAt)
            state.withLock { $0.photos.append(delivery) }
        }

        func photoOutput(
            _ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: (any Error)?
        ) {
            let (continuation, photos) = state.withLock { state in
                defer { state.continuation = nil }
                return (state.continuation, state.photos.sorted { $0.photoCount < $1.photoCount })
            }
            exposure.finish()
            continuation?.resume(returning: photos.isEmpty ? .failure(.captureFailed) : .success(photos))
        }

        private static func delivery(of photo: AVCapturePhoto, data: Data?, takenAt: Date) -> Delivery {
            let pixelFormat = photo.pixelBuffer.map(CVPixelBufferGetPixelFormatType)
            let format: RAWFormat? =
                switch pixelFormat {
                case .some(let type) where AVCapturePhotoOutput.isAppleProRAWPixelFormat(type): .proRAW
                case .some(let type) where AVCapturePhotoOutput.isBayerRAWPixelFormat(type): .bayer
                default: nil
                }
            let dimensions = photo.resolvedSettings.rawPhotoDimensions
            let size = dimensions.width > 0 && dimensions.height > 0 ? (Int(dimensions.width), Int(dimensions.height)) : nil
            let timestamp = photo.timestamp.isNumeric ? photo.timestamp.seconds : nil
            return Delivery(
                data: data, format: format, rawPixelSize: size, flashFired: photo.resolvedSettings.isFlashEnabled,
                exposure: ExposureMetadata(metadata: photo.metadata),
                measuredExposure: CapturedExposure(metadata: photo.metadata, timestampSeconds: timestamp), photoCount: photo.photoCount,
                timestampSeconds: timestamp, capturedAt: takenAt)
        }
    }
#endif
