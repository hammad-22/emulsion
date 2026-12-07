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
    private let lenses: [LensOption]
    private let flashModes: [CameraFlashMode]
    private let captureGate: CaptureGate?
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
    private(set) var lastCaptureFlashMode: CameraFlashMode?
    private(set) var lastCaptureResolution: AppSettings.Resolution?
    private(set) var capturedFormats: [RAWFormat] = []
    /// Each delivered frame's flash mode, in step with `capturedFormats`.
    private(set) var capturedFlashModes: [CameraFlashMode] = []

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

    /// `rawFormats`: what every lens offers. `failingFormats` fail to capture.
    init(
        startError: CameraError? = nil, captureError: CameraError? = nil, lenses: [LensOption] = defaultLenses,
        rawFormats: [RAWFormat] = RAWFormat.allCases, failingFormats: Set<RAWFormat> = [], captureGate: CaptureGate? = nil,
        flashModes: [CameraFlashMode] = CameraFlashMode.allCases, automaticallyDeliversFrames: Bool = true
    ) {
        self.startError = startError
        self.captureError = captureError
        self.rawFormats = rawFormats
        self.failingFormats = failingFormats
        self.lenses = lenses
        self.captureGate = captureGate
        self.flashModes = flashModes
        self.automaticallyDeliversFrames = automaticallyDeliversFrames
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

    public func readExposure() -> CameraExposure? {
        isRunning ? simulatedExposure : nil
    }

    public func changeExposure(_ change: CameraExposure.Change) throws(CameraError) -> CameraCapabilities {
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

    public func capture(_ resolution: AppSettings.Resolution, format: RAWFormat, flashMode: CameraFlashMode) async throws(CameraError)
        -> CapturedPhoto
    {
        lastCaptureResolution = resolution
        lastCaptureFlashMode = flashMode
        guard availableRAWFormats.contains(format) else { throw .rawUnsupported }
        if let captureGate {
            captureGate.started.yield()
            for await _ in captureGate.release { break }
        }
        if let captureError { throw captureError }
        guard !failingFormats.contains(format), let url = sampleURL, let data = try? Data(contentsOf: url) else { throw .captureFailed }
        capturedFormats.append(format)
        capturedFlashModes.append(flashMode)
        let info = CaptureInfo(
            format: format, requestedResolution: resolution, flashMode: flashMode, flashFired: Self.flashFires(flashMode),
            rawPixelSize: Self.rawPixelSize(resolution), lens: lens, exposure: Self.exposure, capturedAt: .now)
        let timestamp = ProcessInfo.processInfo.systemUptime
        return CapturedPhoto(data: data, fileExtension: url.pathExtension, info: info, timestampSeconds: timestamp)
    }

    public func attachViewfinder(_ layer: ViewfinderLayer) {}

    private var capabilities: CameraCapabilities {
        CameraCapabilities(
            lenses: lenses, lens: lens, zoomFactor: zoomFactor,
            rawFormat: rawFormats.contains(.proRAW) ? .proRAW : .bayer,
            availableRAWFormats: availableRAWFormats, unzoomedRAWFormats: rawFormats,
            supportsFullResolution: lens != .ultraWide && zoomFactor == 1,
            exposure: simulatedExposure, flashModes: flashModes)
    }

    /// As on device, Bayer RAW is uncropped only (`AVCameraSource.capture`).
    private var availableRAWFormats: [RAWFormat] {
        zoomFactor == 1 ? rawFormats : rawFormats.filter { $0 != .bayer }
    }

    /// On fires, Off doesn't, and Auto doesn't in the daylight `exposure` describes; deterministic, for tests.
    private static func flashFires(_ mode: CameraFlashMode) -> Bool { mode == .on }

    /// Plausible values for an iPhone's main camera in daylight; the sample itself is a JPEG.
    private static let exposure = ExposureMetadata(exposureSeconds: 1.0 / 120, iso: 80, aperture: 1.78, focalLengthMillimetres: 6.86)

    private static func rawPixelSize(_ resolution: AppSettings.Resolution) -> (width: Int, height: Int) {
        switch resolution {
        case .standard: (4032, 3024)
        case .full: (8064, 6048)
        }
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

    private var sampleIndex: Int { lenses.filter { $0.zoomFactor == 1 }.firstIndex { $0.lens == lens } ?? 0 }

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
