#if os(iOS)
    import AVFoundation
    import os

    /// The device's own cameras capturing RAW, following Apple's AVCam sample. See Packages/EmulsionKit/NOTES.md, "AVCameraSource".
    public actor AVCameraSource: CameraSource {
        private let sessionQueue = DispatchSerialQueue(label: "com.hammad.emulsion.capture-session")
        let frameQueue = DispatchQueue(label: "com.hammad.emulsion.viewfinder-frames")
        public nonisolated var unownedExecutor: UnownedSerialExecutor { sessionQueue.asUnownedSerialExecutor() }

        let session: AVCaptureSession
        let photoOutput = AVCapturePhotoOutput()
        let videoOutput = AVCaptureVideoDataOutput()
        nonisolated let frameDelivery = FrameDelivery()
        nonisolated let eventDelivery = SourceStream.events()
        var isConfigured = false
        /// The active group of `deviceGroups`.
        var devices: [CameraLens: AVCaptureDevice] = [:]
        /// Lenses that share one viewfinder, best first: the rear ones together, then each front camera.
        var deviceGroups: [[CameraLens: AVCaptureDevice]] = []
        private var verifiedNativeZoom: [CameraLens: [CGFloat]] = [:]
        /// The newest capture, until the output can take another.
        private var exposingCapture: Int?
        private var captureCount = 0
        /// Captures not delivered yet: the session keeps its configuration until there are none.
        private var capturesInFlight: Set<Int> = []
        var isChangingExposure = false
        var input: AVCaptureDeviceInput?
        var lens = CameraLens.wide
        var rawFormat = RAWFormat.proRAW
        /// `rawFormat`'s pixel format; nil while no input runs.
        var rawPixelFormat: OSType?
        /// Every RAW pixel format the active lens offers; read only while `rawPixelFormat` is set.
        var rawPixelFormats: [RAWFormat: OSType] = [:]
        var photoDimensions: [PhotoDimensions] = []
        var viewfinderLayer: ViewfinderLayer?
        var rotation: AVCaptureDevice.RotationCoordinator?
        var rotationObservation: NSKeyValueObservation?
        var pressureObservation: NSKeyValueObservation?
        /// The active camera's lowered frame rate; nil at the format's default, which adding its input restores.
        var throttledRate: Int32?
        var subjectAreaChanges: Task<Void, Never>?
        var sessionObservers: [any NSObjectProtocol] = []
        let logger = Logger(subsystem: "com.hammad.emulsion", category: "Camera")

        /// The embedded preview's longest side, in pixels: enough for the editor's "Original" view.
        private static let thumbnailSize = 2048
        /// An exposure change completes on the first frame that has it. Longer than a one-second exposure takes to reach a
        /// frame; a camera that stops first may never deliver one, and would otherwise stay locked to new input.
        private static let exposureChangeTimeout: Duration = .seconds(3)

        public init() { session = AVCaptureSession() }

        /// For tests.
        init(session: sending AVCaptureSession) { self.session = session }

        public nonisolated func frames() -> AsyncStream<CameraFrame> { frameDelivery.stream.makeStream() }

        public nonisolated func events() -> AsyncStream<CameraEvent> { eventDelivery.makeStream() }

        public func start(lens: CameraLens) async throws(CameraError) -> CameraCapabilities {
            try await authorize()
            try configure()
            if input == nil { try use(lens) }
            if subjectAreaChanges == nil { subjectAreaChanges = Task { await self.followSubjectAreaChanges() } }
            if sessionObservers.isEmpty { observeSession() }
            if !session.isRunning { session.startRunningBesideOtherApps() }
            return capabilities
        }

        public func stop() {
            subjectAreaChanges?.cancel()
            subjectAreaChanges = nil
            for observer in sessionObservers { NotificationCenter.default.removeObserver(observer) }
            sessionObservers = []
            // Also while interrupted, when it isn't running: this cancels its restart after the interruption.
            session.stopRunning()
            frameDelivery.discardFrames(before: nil)
            // A capture iOS never finishes would otherwise block the next start.
            capturesInFlight = []
            exposingCapture = nil
        }

        public func select(_ lens: CameraLens, zoomFactor: Double) throws(CameraError) -> CameraCapabilities {
            guard capturesInFlight.isEmpty, !isChangingExposure,
                capabilities.lenses.contains(where: { $0.lens == lens && $0.zoomFactor == zoomFactor })
            else { throw .unavailable }
            try use(lens, zoomFactor: zoomFactor)
            // The output queue can still deliver samples captured before the new zoom was configured.
            frameDelivery.discardFrames(before: session.synchronizationClock?.time)
            return capabilities
        }

        public func use(_ camera: CameraIdentity) throws(CameraError) -> CameraCapabilities {
            guard capturesInFlight.isEmpty, !isChangingExposure,
                let group = deviceGroups.first(where: { $0.values.contains { $0.identity == camera } })
            else { throw .unavailable }
            let previous = (devices, verifiedNativeZoom)
            devices = group
            verifiedNativeZoom = [:]
            do { try use(Self.defaultLens(of: group)) } catch {
                (devices, verifiedNativeZoom) = previous
                throw error
            }
            frameDelivery.discardFrames(before: session.synchronizationClock?.time)
            return capabilities
        }

        public func readExposure() -> CameraExposure? {
            guard session.isRunning, let device = input?.device else { return nil }
            return exposure(on: device)
        }

        public func changeExposure(_ change: CameraExposure.Change) async throws(CameraError) -> CameraCapabilities {
            guard session.isRunning, capturesInFlight.isEmpty, !isChangingExposure, let device = input?.device,
                exposure(on: device)?.accepts(change) == true
            else { throw .exposureUnavailable }
            isChangingExposure = true
            defer {
                isChangingExposure = false
                if session.isRunning {
                    respond(to: CameraPressure(device.systemPressureState.level), ofDevice: ObjectIdentifier(device))
                }
            }
            let applied = await DarkFrameDeadline.result(within: Self.exposureChangeTimeout) { () async -> Result<Void, CameraError> in
                do throws(CameraError) { return .success(try await self.applyExposure(change)) } catch { return .failure(error) }
            }
            try applied?.get()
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

        /// The main shot in `format` exactly as without dark frames; then `highlightBracket`'s dark frames, unless the flash
        /// fired (`CameraSource.capture`).
        public func capture(
            _ resolution: AppSettings.Resolution, format: RAWFormat, flashMode: CameraFlashMode, highlightBracket: HighlightBracket,
            onReady: @escaping @Sendable () -> Void
        ) async throws(CameraError) -> CapturedPhoto {
            guard exposingCapture == nil, !isChangingExposure, session.isRunning, self.rawPixelFormat != nil, let device = input?.device
            else { throw .captureFailed }
            // Checked again here: an unavailable format would make `capturePhoto` raise.
            guard let rawPixelFormat = rawPixelFormats[format], photoOutput.availableRawPhotoPixelFormatTypes.contains(rawPixelFormat)
            else { throw .rawUnsupported }
            let isZoomed = device.videoZoomFactor != 1
            if format == .bayer {
                guard !isZoomed, photoOutput.connection(with: .video)?.videoScaleAndCropFactor == 1
                else { throw .captureFailed }
            }
            captureCount += 1
            let capture = captureCount
            exposingCapture = capture
            capturesInFlight.insert(capture)
            defer {
                capturesInFlight.remove(capture)
                if exposingCapture == capture { exposingCapture = nil }
            }
            let settings = AVCapturePhotoSettings(rawPixelFormatType: rawPixelFormat)
            let flashMode = flashMode != .off && supportedFlashModes(on: device).contains(flashMode) ? flashMode : .off
            settings.flashMode = flashMode.avMode
            let resolution = isZoomed || flashMode == .on ? .standard : resolution
            if let size = PhotoDimensions.choose(resolution, from: photoDimensions) {
                settings.maxPhotoDimensions = CMVideoDimensions(width: size.width, height: size.height)
            }
            // Speed preserves custom exposure and is mandatory for Bayer RAW (AVCapturePhotoOutput.h).
            settings.photoQualityPrioritization = format == .bayer || device.exposureMode == .custom ? .speed : .quality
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
            let lens = lens
            let ready: (@Sendable () async -> Void)? =
                highlightBracket.isOn ? nil : { @Sendable in await self.release(capture, then: onReady) }
            guard let main = try await take(settings, whenExposed: ready).get().last, let data = main.data else { throw .captureFailed }
            let info = CaptureInfo(
                format: main.format ?? format, requestedResolution: resolution, flashMode: flashMode, flashFired: main.flashFired,
                rawPixelSize: main.rawPixelSize, lens: lens, exposure: main.exposure, capturedAt: main.capturedAt)
            func photo(darkFrames: [CapturedDarkFrame] = [], report: HighlightCaptureReport? = nil) -> CapturedPhoto {
                CapturedPhoto(
                    data: data, fileExtension: "dng", info: info, timestampSeconds: main.timestampSeconds,
                    exposure: main.measuredExposure, darkFrames: darkFrames, highlightReport: report)
            }
            // Stopped meanwhile: this photo came too late for dark frames.
            guard highlightBracket.isOn, capturesInFlight.contains(capture) else { return photo() }
            guard !main.flashFired else {
                return photo(report: .unavailable(.flashUsed, requested: highlightBracket, main: main.measuredExposure))
            }
            let previousExposure = exposureToRestore(for: highlightBracket)
            let outcome = await DarkFrameDeadline.result(within: DarkFrameDeadline.timeout) {
                await self.captureDarkFrames(highlightBracket, after: main.measuredExposure)
            }
            if let previousExposure { await restoreExposure(to: previousExposure) }
            let (frames, report) =
                outcome ?? ([], .unavailable(.darkFramesTimedOut, requested: highlightBracket, main: main.measuredExposure))
            return photo(darkFrames: frames, report: report)
        }

        /// Waits until the output can take another photo while `capture` is still processed.
        private func release(_ capture: Int, then onReady: @Sendable () -> Void) async {
            let (readiness, continuation) = AsyncStream.makeStream(of: Bool.self)
            let observation = photoOutput.observe(\.captureReadiness, options: [.initial, .new]) { output, _ in
                continuation.yield(output.captureReadiness == .ready)
            }
            defer { observation.invalidate() }
            for await isReady in readiness where isReady { break }
            guard !Task.isCancelled, exposingCapture == capture else { return }
            exposingCapture = nil
            onReady()
        }

        /// Every photo the request delivers, in order. `whenExposed` runs after the exposure, and is canceled on delivery.
        func take(
            _ settings: AVCapturePhotoSettings, whenExposed: (@Sendable () async -> Void)? = nil
        ) async -> Result<[PhotoCaptureDelegate.Delivery], CameraError> {
            let delegate = PhotoCaptureDelegate()
            let exposed = delegate.exposed
            let afterExposure = whenExposed.map { action in
                Task {
                    for await _ in exposed {}
                    if !Task.isCancelled { await action() }
                }
            }
            defer { afterExposure?.cancel() }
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
            let unzoomed = rawPixelFormat == nil ? [] : RAWFormat.allCases.filter { rawPixelFormats[$0] != nil }
            // Bayer RAW is uncropped only (`capture`).
            let offered = unzoomed.filter { $0 != .bayer || zoomFactor == 1 }
            return CameraCapabilities(
                lenses: LensOption.options(for: devices, nativeZoom: verifiedNativeZoom),
                lens: lens, zoomFactor: zoomFactor, rawFormat: rawFormat, availableRAWFormats: offered, unzoomedRAWFormats: unzoomed,
                supportsFullResolution: zoomFactor == 1 && PhotoDimensions.supportsFullResolution(photoDimensions),
                exposure: input.flatMap { exposure(on: $0.device) },
                flashModes: input.map { supportedFlashModes(on: $0.device) } ?? [.off],
                darkFrames: darkFrameCapabilities(), camera: input?.device.identity,
                cameras: deviceGroups.compactMap { $0[Self.defaultLens(of: $0)]?.identity })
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
