#if os(iOS)
    import AVFoundation
    import os

    /// The back cameras capturing RAW, following Apple's AVCam sample. See Packages/EmulsionKit/NOTES.md, "AVCameraSource".
    public actor AVCameraSource: CameraSource {
        private let sessionQueue = DispatchSerialQueue(label: "com.hammad.emulsion.capture-session")
        let frameQueue = DispatchQueue(label: "com.hammad.emulsion.viewfinder-frames")
        public nonisolated var unownedExecutor: UnownedSerialExecutor { sessionQueue.asUnownedSerialExecutor() }

        let session = AVCaptureSession()
        let photoOutput = AVCapturePhotoOutput()
        let videoOutput = AVCaptureVideoDataOutput()
        nonisolated let frameDelivery = FrameDelivery()
        nonisolated let eventDelivery = SourceStream.events()
        var isConfigured = false
        var devices: [CameraLens: AVCaptureDevice] = [:]
        private var verifiedNativeZoom: [CameraLens: [CGFloat]] = [:]
        private var isCapturingPhoto = false
        var isChangingExposure = false
        var input: AVCaptureDeviceInput?
        var lens = CameraLens.wide
        var rawFormat = RAWFormat.proRAW
        var rawPixelFormat: OSType?
        var photoDimensions: [PhotoDimensions] = []
        var viewfinderLayer: ViewfinderLayer?
        var rotation: AVCaptureDevice.RotationCoordinator?
        var rotationObservation: NSKeyValueObservation?
        var pressureObservation: NSKeyValueObservation?
        /// Per device: a lens keeps its throttled rate while another one runs.
        var throttledRates: [ObjectIdentifier: Int32] = [:]
        var subjectAreaChanges: Task<Void, Never>?
        var sessionObservers: [any NSObjectProtocol] = []
        let logger = Logger(subsystem: "com.hammad.emulsion", category: "Camera")

        /// The embedded preview's longest side, in pixels: enough for the editor's "Original" view.
        private static let thumbnailSize = 2048

        public init() {}

        public nonisolated func frames() -> AsyncStream<CameraFrame> { frameDelivery.stream.makeStream() }

        public nonisolated func events() -> AsyncStream<CameraEvent> { eventDelivery.makeStream() }

        public func start(lens: CameraLens) async throws(CameraError) -> CameraCapabilities {
            try await authorize()
            try configure()
            if input == nil { try use(lens) }
            if subjectAreaChanges == nil { subjectAreaChanges = Task { await self.followSubjectAreaChanges() } }
            if sessionObservers.isEmpty { observeSession() }
            if !session.isRunning { session.startRunning() }
            return capabilities
        }

        public func stop() {
            subjectAreaChanges?.cancel()
            subjectAreaChanges = nil
            for observer in sessionObservers { NotificationCenter.default.removeObserver(observer) }
            sessionObservers = []
            if session.isRunning { session.stopRunning() }
            frameDelivery.discardFrames(before: nil)
        }

        public func select(_ lens: CameraLens, zoomFactor: Double) throws(CameraError) -> CameraCapabilities {
            guard !isCapturingPhoto, !isChangingExposure,
                capabilities.lenses.contains(where: { $0.lens == lens && $0.zoomFactor == zoomFactor })
            else { throw .unavailable }
            try use(lens, zoomFactor: zoomFactor)
            // The output queue can still deliver samples captured before the new zoom was configured.
            frameDelivery.discardFrames(before: session.synchronizationClock?.time)
            return capabilities
        }

        public func readExposure() -> CameraExposure? {
            guard session.isRunning, let device = input?.device else { return nil }
            return exposure(on: device)
        }

        public func changeExposure(_ change: CameraExposure.Change) async throws(CameraError) -> CameraCapabilities {
            guard session.isRunning, !isCapturingPhoto, !isChangingExposure, let device = input?.device,
                exposure(on: device)?.accepts(change) == true
            else { throw .exposureUnavailable }
            isChangingExposure = true
            defer {
                isChangingExposure = false
                if session.isRunning {
                    respond(to: CameraPressure(device.systemPressureState.level), ofDevice: ObjectIdentifier(device))
                }
            }
            try await applyExposure(change, to: device)
            guard session.isRunning else { throw .exposureUnavailable }
            return capabilities
        }

        public func focusAndExpose(at framePoint: CGPoint) {
            guard !isChangingExposure, let device = input?.device else { return }
            let point = FrameGeometry.devicePoint(forFramePoint: framePoint, rotationAngle: frameDelivery.rotationAngle)
            configure(device) {
                if $0.isFocusPointOfInterestSupported, $0.isFocusModeSupported(.autoFocus) {
                    $0.focusPointOfInterest = point
                    $0.focusMode = .autoFocus
                }
                if $0.exposureMode != .custom, $0.isExposurePointOfInterestSupported, $0.isExposureModeSupported(.autoExpose) {
                    $0.exposurePointOfInterest = point
                    $0.exposureMode = .autoExpose
                }
                $0.isSubjectAreaChangeMonitoringEnabled = true
            }
        }

        public func capture(
            _ resolution: AppSettings.Resolution, flashMode: CameraFlashMode, highlightBracket: HighlightBracket
        ) async throws(CameraError) -> CapturedPhoto {
            guard !isCapturingPhoto, !isChangingExposure, session.isRunning, let rawPixelFormat, let device = input?.device,
                photoOutput.availableRawPhotoPixelFormatTypes.contains(rawPixelFormat)
            else { throw .captureFailed }
            let isZoomed = device.videoZoomFactor != 1
            if rawFormat == .bayer {
                guard !isZoomed, photoOutput.connection(with: .video)?.videoScaleAndCropFactor == 1
                else { throw .captureFailed }
            }
            isCapturingPhoto = true
            defer { isCapturingPhoto = false }
            let settings = AVCapturePhotoSettings(rawPixelFormatType: rawPixelFormat)
            if flashMode != .off, supportedFlashModes(on: device).contains(flashMode) {
                settings.flashMode = flashMode.avMode
            }
            if let size = PhotoDimensions.choose(isZoomed || settings.flashMode == .on ? .standard : resolution, from: photoDimensions) {
                settings.maxPhotoDimensions = CMVideoDimensions(width: size.width, height: size.height)
            }
            // Speed preserves custom exposure and is mandatory for Bayer RAW (AVCapturePhotoOutput.h).
            settings.photoQualityPrioritization = rawFormat == .bayer || device.exposureMode == .custom ? .speed : .quality
            if let codec = Self.preferredThumbnailCodec(settings.availableRawEmbeddedThumbnailPhotoCodecTypes) {
                settings.rawEmbeddedThumbnailPhotoFormat = [
                    AVVideoCodecKey: codec, AVVideoWidthKey: Self.thumbnailSize, AVVideoHeightKey: Self.thumbnailSize,
                ]
            }
            if let angle = rotation?.videoRotationAngleForHorizonLevelCapture, let connection = photoOutput.connection(with: .video),
                connection.isVideoRotationAngleSupported(angle)
            {
                connection.videoRotationAngle = angle
            }
            guard let main = try await take(settings).get().last, let data = main.data else { throw .captureFailed }
            guard highlightBracket.isOn else { return CapturedPhoto(data: data, fileExtension: "dng", exposure: main.exposure) }
            guard settings.flashMode == .off else {
                let report = HighlightCaptureReport.unavailable(.flashUsed, requested: highlightBracket, main: main.exposure)
                return CapturedPhoto(data: data, fileExtension: "dng", exposure: main.exposure, highlightReport: report)
            }
            let previousExposure = exposureToRestore(for: highlightBracket)
            let outcome = await DarkFrameDeadline.result(within: DarkFrameDeadline.timeout) {
                await self.captureDarkFrames(highlightBracket, after: main.exposure)
            }
            if let previousExposure { await restoreExposure(to: previousExposure) }
            let (frames, report) =
                outcome ?? ([], .unavailable(.darkFramesTimedOut, requested: highlightBracket, main: main.exposure))
            return CapturedPhoto(data: data, fileExtension: "dng", exposure: main.exposure, darkFrames: frames, highlightReport: report)
        }

        /// Every photo the request delivers, in order.
        func take(_ settings: AVCapturePhotoSettings) async -> Result<[PhotoCaptureDelegate.Delivered], CameraError> {
            let delegate = PhotoCaptureDelegate()
            let result = await withCheckedContinuation { continuation in
                delegate.deliver(to: continuation)
                photoOutput.capturePhoto(with: settings, delegate: delegate)
            }
            withExtendedLifetime(delegate) {}
            return result
        }

        public func darkFrameCapabilities() -> DarkFrameCapabilities? {
            guard let device = input?.device else { return nil }
            return DarkFrameCapabilities(
                bayerRAWAvailable: bayerPixelFormat != nil, maxBracketedPhotoCount: photoOutput.maxBracketedCapturePhotoCount,
                supportsCustomExposure: device.isExposureModeSupported(.custom),
                minExposureSeconds: device.activeFormat.minExposureDuration.seconds, minISO: Double(device.activeFormat.minISO),
                exposureSeconds: device.exposureDuration.seconds, iso: Double(device.iso), lensAperture: Double(device.lensAperture),
                zoomFactor: Double(device.videoZoomFactor))
        }

        public func attachViewfinder(_ layer: ViewfinderLayer) {
            viewfinderLayer = layer
            if let device = input?.device { trackRotation(of: device) }
        }

        private var capabilities: CameraCapabilities {
            let zoomFactor = Double(input?.device.videoZoomFactor ?? 1)
            // Only advertise crops from lenses whose RAW output has been configured.
            if let device = input?.device {
                verifiedNativeZoom[lens] = rawFormat == .proRAW ? device.nativeZoomStops : []
            }
            return CameraCapabilities(
                lenses: LensOption.options(for: devices, nativeZoom: verifiedNativeZoom),
                lens: lens, zoomFactor: zoomFactor, rawFormat: rawFormat,
                supportsFullResolution: zoomFactor == 1 && PhotoDimensions.supportsFullResolution(photoDimensions),
                exposure: input.flatMap { exposure(on: $0.device) },
                flashModes: input.map { supportedFlashModes(on: $0.device) } ?? [.off],
                darkFrames: darkFrameCapabilities())
        }

        private func supportedFlashModes(on device: AVCaptureDevice) -> [CameraFlashMode] {
            guard device.hasFlash else { return [.off] }
            let supported = photoOutput.supportedFlashModes
            return CameraFlashMode.allCases.filter { $0 == .off || supported.contains($0.avMode) }
        }

        private static func preferredThumbnailCodec(_ available: [AVVideoCodecType]) -> AVVideoCodecType? {
            available.contains(.jpeg) ? .jpeg : available.first
        }
    }
    extension CameraFlashMode {
        fileprivate var avMode: AVCaptureDevice.FlashMode {
            switch self {
            case .off: .off
            case .on: .on
            case .auto: .auto
            }
        }
    }
#endif
