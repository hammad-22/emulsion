#if os(iOS)
    import AVFoundation
    import Synchronization

    final class FrameDelivery: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, Sendable {
        let stream = SourceStream.frames()
        private let angle = Mutex<Double>(0)
        private let lensSwitchTime = Mutex<CMTime?>(nil)

        var rotationAngle: Double {
            get { angle.withLock { $0 } }
            set { angle.withLock { $0 = newValue } }
        }

        func discardFrames(before time: CMTime?) {
            lensSwitchTime.withLock { $0 = time }
        }

        func acceptsFrame(at time: CMTime) -> Bool {
            lensSwitchTime.withLock { cutoff in
                guard let cutoff else { return true }
                return time.isNumeric && time >= cutoff
            }
        }

        func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
            guard acceptsFrame(at: sampleBuffer.presentationTimeStamp), let buffer = sampleBuffer.imageBuffer else { return }
            stream.yield(CameraFrame(pixelBuffer: buffer, rotationAngle: rotationAngle))
        }
    }
#endif
