#if os(iOS)
    import AVFoundation
    import Synchronization

    final class PhotoCaptureDelegate: NSObject, AVCapturePhotoCaptureDelegate, Sendable {
        /// What the camera delivered, read in its callback since `AVCapturePhoto` isn't `Sendable`.
        struct Delivery: Sendable {
            let data: Data
            /// Read from the RAW pixel buffer's format; nil if there is none or it is neither ProRAW nor Bayer.
            let format: RAWFormat?
            let rawPixelSize: (width: Int, height: Int)?
            let flashFired: Bool
            let exposure: ExposureMetadata
            let timestampSeconds: Double?
            let capturedAt: Date
        }

        private struct State {
            var continuation: CheckedContinuation<Result<Delivery, CameraError>, Never>?
            var delivery: Delivery?
        }
        private let state = Mutex(State())

        func deliver(to continuation: CheckedContinuation<Result<Delivery, CameraError>, Never>) {
            state.withLock { $0.continuation = continuation }
        }

        func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: (any Error)?) {
            let delivery = error == nil ? photo.fileDataRepresentation().map { Self.delivery(of: photo, data: $0) } : nil
            state.withLock { $0.delivery = delivery }
        }

        func photoOutput(
            _ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: (any Error)?
        ) {
            let (continuation, delivery) = state.withLock { state in
                defer { state.continuation = nil }
                return (state.continuation, state.delivery)
            }
            continuation?.resume(returning: delivery.map(Result.success) ?? .failure(.captureFailed))
        }

        private static func delivery(of photo: AVCapturePhoto, data: Data) -> Delivery {
            let pixelFormat = photo.pixelBuffer.map(CVPixelBufferGetPixelFormatType)
            let format: RAWFormat? =
                switch pixelFormat {
                case .some(let type) where AVCapturePhotoOutput.isAppleProRAWPixelFormat(type): .proRAW
                case .some(let type) where AVCapturePhotoOutput.isBayerRAWPixelFormat(type): .bayer
                default: nil
                }
            let dimensions = photo.resolvedSettings.rawPhotoDimensions
            let size = dimensions.width > 0 && dimensions.height > 0 ? (Int(dimensions.width), Int(dimensions.height)) : nil
            return Delivery(
                data: data, format: format, rawPixelSize: size, flashFired: photo.resolvedSettings.isFlashEnabled,
                exposure: ExposureMetadata(metadata: photo.metadata),
                timestampSeconds: photo.timestamp.isNumeric ? photo.timestamp.seconds : nil, capturedAt: .now)
        }
    }
#endif
