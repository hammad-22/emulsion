import CoreGraphics
import CoreVideo
import Foundation
import ImageIO

/// A stand-in camera for the Simulator and tests. See Packages/EmulsionKit/NOTES.md, "MockCameraSource".
public actor MockCameraSource: CameraSource {
    static let frameSize = CGSize(width: 768, height: 1024)
    /// About 30 fps, the camera's viewfinder rate.
    private static let frameInterval: Duration = .milliseconds(33)
    /// Artistic: the fraction of a sample the crop pans across, and one sweep in seconds.
    private static let drift = (pan: 0.25, period: 8.0)

    private let startError: CameraError?
    private let captureError: CameraError?
    private let rawFormats: [RAWFormat]
    private let failingFormats: Set<RAWFormat>
    private let rearLenses: [LensOption]
    private let camerasWithoutRAW: Set<CameraIdentity>
    private let cameras: [CameraIdentity]
    private var camera = MockCameraSource.rearCamera
    private let flashModes: [CameraFlashMode]
    private let captureGate: CaptureGate?
    private let exposureGate: CaptureGate?
    /// Whether the next photo can be taken while this one is processed, and how long that takes for each; the last time
    /// repeats.
    private let overlapsCaptures: Bool
    private var processingTimes: [Duration]
    private let canned: CannedCapture?
    private let darkFramesFail: Bool
    /// Dark frames that never arrive in time, as a capture whose completion never fires; and the wait for them: nil waits
    /// for the frames however long they take, so a slow test machine can't turn a delivery into a timeout.
    private let darkFramesHang: Bool
    private let darkFrameTimeout: Duration?
    private let automaticallyDeliversFrames: Bool
    private nonisolated let stream = SourceStream.frames()
    private nonisolated let eventStream = SourceStream.events()
    private var lens = CameraLens.wide
    private var zoomFactor = 1.0
    private var automaticISO: Float = 100
    private var manualExposure: (shutterSeconds: Double, iso: Float)?
    private var delivery: Task<Void, Never>?
    private var isInterrupted = false
    private var samples: [CGImage] = []

    private(set) var isRunning = false
    private(set) var lastFocusPoint: CGPoint?
    private(set) var lastCaptureResolution: AppSettings.Resolution?
    /// Every dark-frame bracket asked for, in order; for tests.
    private(set) var darkFrameRequests: [HighlightBracket] = []
    private(set) var capturedFormats: [RAWFormat] = []
    /// Each delivered frame's flash mode, in step with `capturedFormats`.
    private(set) var capturedFlashModes: [CameraFlashMode] = []

    nonisolated static let rearCamera = CameraIdentity(id: "stand-in-rear", isFront: false)
    nonisolated static let frontCamera = CameraIdentity(id: "stand-in-front", isFront: true)
    private static let frontLens = LensOption(lens: .ultraWide, magnification: 1)
    /// An open iPhone Duo with the app on its outer display: the rear lenses point at the viewer.
    public static let turnedAround = CameraDirections(toward: [rearCamera], away: [frontCamera])

    private static let defaultLenses = [
        LensOption(lens: .ultraWide, magnification: 0.5), LensOption(lens: .wide, magnification: 1),
        LensOption(lens: .telephoto, magnification: 4),
    ]

    public init() {
        self.init(startError: nil)
    }

    public init(failingStartWith error: CameraError) {
        self.init(startError: error)
    }

    /// Takes the next photo while earlier ones are still processed, slowly enough to see them counted.
    public static func withSlowProcessing() -> MockCameraSource {
        MockCameraSource(overlapsCaptures: true, processingTimes: [.seconds(6)])
    }

    /// Every photo fails after a few seconds, long enough to open the library meanwhile.
    public static func withSlowFailures() -> MockCameraSource {
        MockCameraSource(captureError: .captureFailed, overlapsCaptures: true, processingTimes: [.seconds(6)])
    }

    /// Five zoom stops, as a Pro iPhone has with its native crops.
    public static func withNativeZoom() -> MockCameraSource {
        MockCameraSource(lenses: [
            LensOption(lens: .ultraWide, magnification: 0.5), LensOption(lens: .wide, magnification: 1),
            LensOption(lens: .wide, magnification: 2, zoomFactor: 2), LensOption(lens: .telephoto, magnification: 4),
            LensOption(lens: .telephoto, magnification: 8, zoomFactor: 2),
        ])
    }

    /// `rawFormats`: what every lens offers. `failingFormats` fail to capture.
    init(
        startError: CameraError? = nil, captureError: CameraError? = nil, lenses: [LensOption] = defaultLenses,
        rawFormats: [RAWFormat] = RAWFormat.allCases, failingFormats: Set<RAWFormat> = [], captureGate: CaptureGate? = nil,
        flashModes: [CameraFlashMode] = CameraFlashMode.allCases, automaticallyDeliversFrames: Bool = true,
        canned: CannedCapture? = nil, darkFramesFail: Bool = false, darkFramesHang: Bool = false, darkFrameTimeout: Duration? = nil,
        exposureGate: CaptureGate? = nil, overlapsCaptures: Bool = false, processingTimes: [Duration] = [],
        frontCameras: [CameraIdentity] = [frontCamera], camerasWithoutRAW: Set<CameraIdentity> = []
    ) {
        self.startError = startError
        self.captureError = captureError
        self.rawFormats = rawFormats
        self.failingFormats = failingFormats
        rearLenses = lenses
        self.camerasWithoutRAW = camerasWithoutRAW
        cameras = [Self.rearCamera] + frontCameras
        self.captureGate = captureGate
        self.exposureGate = exposureGate
        self.overlapsCaptures = overlapsCaptures
        self.processingTimes = processingTimes
        self.flashModes = flashModes
        self.automaticallyDeliversFrames = automaticallyDeliversFrames
        self.canned = canned
        self.darkFramesFail = darkFramesFail
        self.darkFramesHang = darkFramesHang
        self.darkFrameTimeout = darkFrameTimeout
    }

    /// A main frame and a dark frame for any stop count (nil: that frame never arrives), in place of the samples.
    struct CannedCapture: Sendable {
        let main: Data
        let fileExtension: String
        let darkFrame: @Sendable (_ stops: Double) -> Data?
    }

    struct CaptureGate {
        let started: AsyncStream<Void>.Continuation
        let release: AsyncStream<Void>
    }

    public nonisolated func frames() -> AsyncStream<CameraFrame> { stream.makeStream() }

    public nonisolated func events() -> AsyncStream<CameraEvent> { eventStream.makeStream() }

    public func emit(_ event: CameraEvent) {
        switch event {
        case .interrupted: isInterrupted = true
        case .interruptionEnded: isInterrupted = false
        case .failed, .pressure: break
        }
        eventStream.yield(event)
    }

    public func start(lens: CameraLens) throws(CameraError) -> CameraCapabilities {
        if let startError { throw startError }
        guard !lenses.isEmpty else { throw .unavailable }
        guard !rawFormats.isEmpty else { throw .rawUnsupported }
        if automaticallyDeliversFrames, samples.isEmpty { samples = PhotoStore.sampleURLs.compactMap(Self.panningSample) }
        if self.lens != lens || !lenses.contains(where: { $0.lens == lens }) {
            self.lens = lenses.contains { $0.lens == lens } ? lens : lenses[0].lens
            zoomFactor = 1
            manualExposure = nil
        }
        isRunning = true
        if automaticallyDeliversFrames, delivery == nil { delivery = Task { await deliverFrames() } }
        return capabilities
    }

    public func stop() {
        delivery?.cancel()
        delivery = nil
        isInterrupted = false
        isRunning = false
    }

    func sendFrame(_ frame: CameraFrame) { stream.yield(frame) }

    func finishFrames() { stream.finish() }

    public func select(_ lens: CameraLens, zoomFactor: Double) throws(CameraError) -> CameraCapabilities {
        guard lenses.contains(where: { $0.lens == lens && $0.zoomFactor == zoomFactor }) else { throw .unavailable }
        if self.lens != lens { manualExposure = nil }
        self.lens = lens
        self.zoomFactor = zoomFactor
        return capabilities
    }

    public func use(_ camera: CameraIdentity) throws(CameraError) -> CameraCapabilities {
        guard cameras.contains(camera) else { throw .unavailable }
        guard !camerasWithoutRAW.contains(camera) else { throw .rawUnsupported }
        self.camera = camera
        lens = lenses.contains { $0.lens == .wide } ? .wide : lenses[0].lens
        zoomFactor = 1
        manualExposure = nil
        return capabilities
    }

    private var lenses: [LensOption] { camera.isFront ? [Self.frontLens] : rearLenses }

    public func readExposure() -> CameraExposure? {
        isRunning ? simulatedExposure : nil
    }

    public func changeExposure(_ change: CameraExposure.Change) async throws(CameraError) -> CameraCapabilities {
        if let exposureGate {
            exposureGate.started.yield()
            for await _ in exposureGate.release { break }
        }
        let exposure = simulatedExposure
        guard exposure.accepts(change) else { throw .unavailable }
        switch change {
        case .automatic: manualExposure = nil
        case .shutter(let seconds): manualExposure = (seconds, exposure.iso)
        case .iso(let iso): manualExposure = (exposure.shutterSeconds, iso)
        case .aperture: throw .unavailable
        }
        return capabilities
    }

    func simulateMeteredISO(_ iso: Float) {
        automaticISO = iso
    }

    public func focusAndExpose(at framePoint: CGPoint) {
        lastFocusPoint = framePoint
    }

    public func capture(
        _ resolution: AppSettings.Resolution, format: RAWFormat, flashMode: CameraFlashMode, highlightBracket: HighlightBracket,
        onReady: @escaping @Sendable () -> Void
    ) async throws(CameraError) -> CapturedPhoto {
        lastCaptureResolution = resolution
        guard availableRAWFormats.contains(format) else { throw .rawUnsupported }
        if overlapsCaptures, !highlightBracket.isOn { onReady() }
        let wasRunning = isRunning
        if let processingTime = processingTimes.first {
            if processingTimes.count > 1 { processingTimes.removeFirst() }
            try? await Task.sleep(for: processingTime)
        }
        if let captureGate {
            captureGate.started.yield()
            for await _ in captureGate.release { break }
        }
        // As on a device, a session stopped under a photo loses it.
        guard isRunning || !wasRunning else { throw .captureFailed }
        if let captureError { throw captureError }
        guard !failingFormats.contains(format), let frame = mainFrame else { throw .captureFailed }
        let (data, fileExtension) = frame
        capturedFormats.append(format)
        capturedFlashModes.append(flashMode)
        let info = CaptureInfo(
            format: format, requestedResolution: resolution, flashMode: flashMode, flashFired: Self.flashFires(flashMode),
            rawPixelSize: Self.rawPixelSize(resolution), lens: lens, exposure: Self.infoExposure, capturedAt: .now)
        let main = Self.exposure(Self.mainExposure, timestampSeconds: 0)
        func photo(darkFrames: [CapturedDarkFrame] = [], report: HighlightCaptureReport? = nil) -> CapturedPhoto {
            CapturedPhoto(
                data: data, fileExtension: fileExtension, info: info, timestampSeconds: nil, exposure: main,
                darkFrames: darkFrames, highlightReport: report)
        }
        guard highlightBracket.isOn else { return photo() }
        // As on a device, what counts is whether the flash fired: the mock's auto never fires (it has no dark scene).
        guard flashMode != .on else {
            return photo(report: .unavailable(.flashUsed, requested: highlightBracket, main: main))
        }
        darkFrameRequests.append(highlightBracket)
        let outcome: ([CapturedDarkFrame], HighlightCaptureReport)?
        if let darkFrameTimeout {
            outcome = await DarkFrameDeadline.result(within: darkFrameTimeout) {
                await self.darkFrames(highlightBracket, after: main, fallback: data)
            }
        } else {
            outcome = await darkFrames(highlightBracket, after: main, fallback: data)
        }
        let (frames, report) = outcome ?? ([], .unavailable(.darkFramesTimedOut, requested: highlightBracket, main: main))
        return photo(darkFrames: frames, report: report)
    }

    public func darkFrameCapabilities() -> DarkFrameCapabilities? { Self.darkFrameCapabilities }

    /// Without canned frames the stand-in's dark frames are the sample itself: not RAW, so nothing is measured, but
    /// the Simulator runs the whole path.
    private func darkFrames(
        _ bracket: HighlightBracket, after main: CapturedExposure, fallback: Data
    ) async -> ([CapturedDarkFrame], HighlightCaptureReport) {
        // An unstructured task ignores the deadline's cancellation, as a camera callback that never fires.
        if darkFramesHang { await Task { try? await Task.sleep(for: .seconds(3600)) }.value }
        let plan = DarkFramePlan(current: Self.mainExposure, limits: Self.limits, requestedStops: bracket.requestedStops)
        let device = (Self.mainExposure, Self.fNumber)
        if darkFramesFail {
            return (
                [],
                HighlightCaptureReport(
                    requested: bracket, modeUsed: .off, issue: .captureFailed, failure: "stand-in dark frame failure",
                    device: device, main: main, planned: plan.frames)
            )
        }
        var frames: [CapturedDarkFrame] = []
        for (i, planned) in plan.frames.enumerated() {
            guard let data = canned.map({ $0.darkFrame(planned.plannedStops) }) ?? fallback else { break }
            let taken = Self.exposure(planned.exposure, timestampSeconds: Self.frameSeconds * Double(i + 1))
            frames.append(CapturedDarkFrame(data: data, exposure: taken, plannedStops: planned.plannedStops))
        }
        let report = HighlightCaptureReport(
            requested: bracket, modeUsed: bracket.mode, issue: frames.count < plan.frames.count ? .incompleteDelivery : nil,
            device: device, main: main, planned: plan.frames, delivered: frames.map(\.exposure),
            addedCaptureMilliseconds: Self.frameSeconds * Double(frames.count) * 1000)
        return (frames, report)
    }

    private var mainFrame: (data: Data, fileExtension: String)? {
        if let canned { return (canned.main, canned.fileExtension) }
        guard let url = sampleURL, let data = try? Data(contentsOf: url) else { return nil }
        return (data, url.pathExtension)
    }

    /// Stand-in values, not a device's: 1/60 s at ISO 400 and f/1.78, within limits like a phone's main camera.
    static let mainExposure = DarkFramePlan.Exposure(seconds: 1.0 / 60, iso: 400)
    static let fNumber = 1.78
    private static let frameSeconds = frameInterval / .seconds(1)
    static let limits = DarkFramePlan.Limits(minSeconds: 1e-5, maxSeconds: 1, minISO: 50, maxISO: 6400)
    private static let darkFrameCapabilities = DarkFrameCapabilities(
        bayerRAWAvailable: true, maxBracketedPhotoCount: 3, supportsCustomExposure: true, minExposureSeconds: limits.minSeconds,
        minISO: limits.minISO, exposureSeconds: mainExposure.seconds, iso: mainExposure.iso, lensAperture: fNumber, zoomFactor: 1)

    private static func exposure(_ exposure: DarkFramePlan.Exposure, timestampSeconds: Double) -> CapturedExposure {
        CapturedExposure(exposureSeconds: exposure.seconds, iso: exposure.iso, fNumber: fNumber, timestampSeconds: timestampSeconds)
    }

    /// On fires, Off doesn't, and Auto doesn't in the scene `infoExposure` describes; deterministic, for tests.
    private static func flashFires(_ mode: CameraFlashMode) -> Bool { mode == .on }

    /// The main frame's exposure as `CaptureInfo` records it, with the stand-in lens's focal length; the sample itself is
    /// a JPEG.
    private static let infoExposure = ExposureMetadata(
        exposureSeconds: mainExposure.seconds, iso: mainExposure.iso, aperture: fNumber, focalLengthMillimetres: 6.86)

    private static func rawPixelSize(_ resolution: AppSettings.Resolution) -> (width: Int, height: Int) {
        switch resolution {
        case .standard: (4032, 3024)
        case .full: (8064, 6048)
        }
    }

    public func attachViewfinder(_ layer: ViewfinderLayer) {}

    private var capabilities: CameraCapabilities {
        CameraCapabilities(
            lenses: lenses, lens: lens, zoomFactor: zoomFactor,
            rawFormat: rawFormats.contains(.proRAW) ? .proRAW : .bayer,
            availableRAWFormats: availableRAWFormats, unzoomedRAWFormats: rawFormats,
            supportsFullResolution: lens != .ultraWide && zoomFactor == 1,
            exposure: simulatedExposure, flashModes: camera.isFront ? [.off] : flashModes, darkFrames: Self.darkFrameCapabilities,
            camera: camera, cameras: cameras)
    }

    /// As on device, Bayer RAW is uncropped only (`AVCameraSource.capture`).
    private var availableRAWFormats: [RAWFormat] {
        zoomFactor == 1 ? rawFormats : rawFormats.filter { $0 != .bayer }
    }

    private var simulatedExposure: CameraExposure {
        // A deterministic fixed-aperture camera fixture.
        let aperture: Float =
            switch lens {
            case .ultraWide: 2.2
            case .wide: 1.8
            case .telephoto: 2.8
            }
        return CameraExposure(
            isManual: manualExposure != nil, shutterSeconds: manualExposure?.shutterSeconds ?? 1.0 / 60,
            iso: manualExposure?.iso ?? automaticISO, aperture: aperture,
            shutterStops: CameraExposure.shutterStops(in: (1.0 / 4_000)...(1.0 / 3)),
            isoStops: CameraExposure.isoStops(in: 50...1_600),
            apertureStops: [])
    }

    private var sampleIndex: Int {
        camera.isFront ? rearLenses.count : lenses.filter { $0.zoomFactor == 1 }.firstIndex { $0.lens == lens } ?? 0
    }

    private var sampleURL: URL? {
        let urls = PhotoStore.sampleURLs
        return urls.isEmpty ? nil : urls[sampleIndex % urls.count]
    }

    private func deliverFrames() async {
        let start = ContinuousClock.now
        while !Task.isCancelled {
            if !isInterrupted, let next = frame(at: start.duration(to: .now) / .seconds(1)) { stream.yield(next) }
            try? await Task.sleep(for: Self.frameInterval)
        }
    }

    func frame(at seconds: Double) -> CameraFrame? {
        guard !samples.isEmpty else { return nil }
        let sample = samples[sampleIndex % samples.count]
        let room = CGSize(width: CGFloat(sample.width) - Self.frameSize.width, height: CGFloat(sample.height) - Self.frameSize.height)
        let travel = room.width * (0.5 + 0.5 * sin(seconds * 2 * .pi / Self.drift.period))
        let origin = CGPoint(x: min(max(travel.rounded(), 0), room.width), y: min(max((room.height / 2).rounded(), 0), room.height))
        let crop = CGRect(origin: origin, size: Self.frameSize)
        return sample.cropping(to: crop).flatMap(CameraFrame.init(drawing:))
    }

    private static func panningSample(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }
        let scale = max(frameSize.width / CGFloat(image.width), frameSize.height / CGFloat(image.height)) * (1 + drift.pan)
        let width = Int((CGFloat(image.width) * scale).rounded(.up))
        let height = Int((CGFloat(image.height) * scale).rounded(.up))
        guard
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CameraFrame.sRGB,
                bitmapInfo: CameraFrame.bgra)
        else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }
}
