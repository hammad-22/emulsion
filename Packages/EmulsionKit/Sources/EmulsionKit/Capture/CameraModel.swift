import CoreGraphics
import EmulsionCore
import Foundation
import Observation

/// The camera screen's state. See Packages/EmulsionKit/NOTES.md, "CameraModel".
@MainActor @Observable
public final class CameraModel {
    public enum Status: Equatable, Sendable {
        case idle, starting, running, unauthorized, restricted, unavailable
        case interrupted(CameraInterruption)

        init(startFailure error: CameraError) {
            switch error {
            case .notAuthorized: self = .unauthorized
            case .restricted: self = .restricted
            default: self = .unavailable
            }
        }
    }

    public struct ViewfinderImage: Sendable {
        public let image: CGImage
        public let zoom: LensOption?
        let camera: CameraIdentity?
        public var aspectRatio: CGFloat { CGFloat(image.width) / CGFloat(image.height) }

        /// People expect to see themselves as in a mirror; the photo itself is never mirrored.
        public func isMirrored(in directions: CameraDirections) -> Bool {
            camera.map(directions.facesViewer) ?? false
        }
    }

    public var status: Status {
        if lifecycle == .running, let interruption { .interrupted(interruption) } else { lifecycle }
    }
    public private(set) var pressure = CameraPressure.nominal
    public private(set) var capabilities: CameraCapabilities?
    public private(set) var isCapturing = false
    private var requestedFlashMode = CameraFlashMode.off
    public var flashMode: CameraFlashMode {
        capabilities?.flashModes.contains(requestedFlashMode) == true ? requestedFlashMode : .off
    }
    /// Seen from the viewfinder.
    public private(set) var directions = CameraDirections.byPosition
    /// Whether the viewfinder's camera points at the person holding the phone.
    public var facesViewer: Bool { capabilities?.camera.map(directions.facesViewer) ?? false }
    public var canSwitchCamera: Bool { oppositeCamera != nil }
    private var oppositeCamera: CameraIdentity? {
        guard let capabilities, let camera = capabilities.camera else { return nil }
        let usable = capabilities.cameras.filter { !camerasWithoutRAW.contains($0) }
        // A front camera pointing away can be left with no opposite; the rear lenses are still better than it.
        return directions.opposite(of: camera, among: usable) ?? (camera.isFront ? usable.first { !$0.isFront } : nil)
    }
    /// Known only after trying: AVFoundation lists RAW formats for a connected camera.
    private var camerasWithoutRAW: Set<CameraIdentity> = []
    /// What the active camera was last checked against.
    @ObservationIgnored private var followedDirections = CameraDirections.byPosition
    private var isSelectingLens = false
    private var isChangingExposure = false
    public var acceptsInput: Bool { status == .running && !isCapturing && !isSelectingLens && !isChangingExposure }
    /// Whether Camera Control and the volume buttons are the shutter. Unlike `acceptsInput` it holds through a capture, so a
    /// quick second press doesn't change the volume.
    public var handlesHardwareShutter: Bool { status == .running && error == nil }
    /// The stop shown while the user drags an exposure ruler, not applied yet; nil at rest.
    @ObservationIgnored public var dialedExposure: CameraExposure.Change?
    @ObservationIgnored private var hasWaitingPress = false
    /// The photos the latest shutter press stored, in capture order; kept when a press stores none.
    public private(set) var lastCaptures: [CaptureResult] = []
    public var lastCapture: PhotoRecord? { lastCaptures.last?.photo }
    /// 0…1 of the upright frame, until the reticle fades.
    public private(set) var focusPoint: CGPoint?
    public private(set) var captureCount = 0
    /// Set it to nil once shown.
    public var error: CameraError?
    /// Filled only while `recordsViewfinderTiming` is on, sparing release builds 30 changes a second.
    public private(set) var viewfinderTiming = ViewfinderTiming()
    @ObservationIgnored public var recordsViewfinderTiming = false
    /// Told about every stored capture; nil stores nothing beyond the photo itself.
    @ObservationIgnored public var captureRecorder: (@MainActor (PhotoRecord.ID, CaptureInfo) -> Void)?
    public let autoSaver: CaptureAutoSaver
    public var recipe: Recipe {
        get { settings.recipe }
        set { settings.recipe = newValue }
    }

    private var lifecycle = Status.idle
    private var interruption: CameraInterruption?
    /// `start` still waits for the renderer once the source runs, so the session can fail in between.
    @ObservationIgnored private var hasFailedWhileStarting = false
    /// Counts starts and stops: a start still in flight after either is outdated.
    @ObservationIgnored private var latestAttempt = 0
    private let source: any CameraSource
    private let store: PhotoStore
    private let viewfinderRenderer: any CameraViewfinderRendering
    private let settings: AppSettings
    @ObservationIgnored private var recipeFrames: SourceStream<CameraFrame>?
    @ObservationIgnored private let companionImageStream = SourceStream<ViewfinderImage>(bufferingPolicy: .bufferingNewest(1))
    /// The latest `follow`, kept so tests can wait for it.
    @ObservationIgnored private(set) var directionChange: Task<Void, Never>?
    @ObservationIgnored private var nextRecipeFrame: ContinuousClock.Instant?
    @ObservationIgnored private var lastLensSelection: ContinuousClock.Instant?
    @ObservationIgnored private var hasReportedViewfinderFailure = false
    @ObservationIgnored private var focusReset: Task<Void, Never>?
    private static let recipePreviewInterval: Duration = .milliseconds(100)
    @ObservationIgnored var focusIndicatorDuration: Duration = .seconds(1.5)

    public convenience init(source: any CameraSource, store: PhotoStore, settings: AppSettings) {
        self.init(source: source, store: store, settings: settings, viewfinderRenderer: store.renderService)
    }

    init(
        source: any CameraSource, store: PhotoStore, settings: AppSettings, viewfinderRenderer: any CameraViewfinderRendering,
        autoSaver: CaptureAutoSaver? = nil
    ) {
        self.source = source
        self.store = store
        self.settings = settings
        self.viewfinderRenderer = viewfinderRenderer
        self.autoSaver = autoSaver ?? CaptureAutoSaver(store: store, settings: settings)
        followEvents()
    }

    private func followEvents() {
        let events = source.events()
        Task { [weak self] in
            for await event in events {
                guard let self else { return }
                handle(event)
            }
        }
    }

    func handle(_ event: CameraEvent) {
        switch event {
        case .interrupted(let reason):
            // Queued before `stop`: the next start reports a camera that's still taken.
            guard lifecycle == .starting || lifecycle == .running else { return }
            interruption = reason
        case .interruptionEnded: interruption = nil
        case .pressure(let level): if pressure != level { pressure = level }
        case .failed:
            switch lifecycle {
            case .starting: hasFailedWhileStarting = true
            case .running:
                interruption = nil
                lifecycle = .unavailable
            default: break
            }
        }
    }

    public func start() async {
        guard lifecycle != .starting, lifecycle != .running else { return }
        lifecycle = .starting
        hasFailedWhileStarting = false
        latestAttempt += 1
        let attempt = latestAttempt
        let renderer = viewfinderRenderer
        // A renderer that can't be prepared fails on the first frame instead; the camera still starts.
        async let prepared: Void? = try? renderer.prepareViewfinder()
        let result: Result<CameraCapabilities, CameraError>
        do {
            result = .success(try await source.start(lens: capabilities?.lens ?? .wide))
        } catch {
            result = .failure(error)
        }
        _ = await prepared
        guard attempt == latestAttempt else {
            let newerStartOwnsSource = lifecycle == .starting || lifecycle == .running
            if !newerStartOwnsSource { await source.stop() }
            return
        }
        do {
            capabilities = try result.get()
            lifecycle = .running
            if hasFailedWhileStarting { handle(.failed) }
        } catch {
            lifecycle = Status(startFailure: error)
            if lifecycle == .unavailable { self.error = error }
        }
    }

    public func stop() async {
        guard lifecycle == .starting || lifecycle == .running || lifecycle == .unavailable else { return }
        lifecycle = .idle
        latestAttempt += 1
        recipeFrames?.finish()
        recipeFrames = nil
        interruption = nil
        dialedExposure = nil
        hasWaitingPress = false
        await source.stop()
    }

    public func select(_ lens: CameraLens, zoomFactor: Double = 1) async {
        guard acceptsInput, let current = capabilities,
            lens != current.lens || zoomFactor != current.zoomFactor
        else { return }
        await change { () throws(CameraError) in try await source.select(lens, zoomFactor: zoomFactor) }
    }

    /// Between the camera pointing away and the one facing the person holding the phone.
    public func switchCamera() async {
        guard acceptsInput, let oppositeCamera else { return }
        await use(oppositeCamera)
    }

    /// Directions seen from the viewfinder, which change as an iPhone Duo folds. A front camera turned away from the viewer
    /// is replaced once the camera is free, so a photo in flight finishes on its own camera. Rear lenses always stay: they
    /// are the better cameras, and one turned toward the viewer is how Duo takes a selfie with it.
    public func follow(_ directions: CameraDirections) {
        self.directions = directions
        directionChange?.cancel()
        directionChange = Task { [weak self] in
            // Checks the model itself: the emitted value can be out of date by the time it arrives.
            for await _ in Observations({ [weak self] in self?.acceptsInput }) where self?.acceptsInput != false { break }
            guard !Task.isCancelled, let self else { return }
            let previous = followedDirections
            followedDirections = directions
            guard let camera = capabilities?.camera, camera.isFront, previous.facesViewer(camera), !directions.facesViewer(camera),
                let oppositeCamera
            else { return }
            await use(oppositeCamera)
        }
    }

    private func use(_ camera: CameraIdentity) async {
        switch await change({ () throws(CameraError) in try await source.use(camera) }) {
        case nil: focusPoint = nil
        case .rawUnsupported: camerasWithoutRAW.insert(camera)
        default: break
        }
    }

    /// Holds the last frame on screen while the source swaps lenses or cameras.
    @discardableResult
    private func change(_ swap: () async throws(CameraError) -> CameraCapabilities) async -> CameraError? {
        isSelectingLens = true
        defer {
            isSelectingLens = false
            takeWaitingPress()
        }
        do {
            let updated = try await swap()
            guard lifecycle == .running else { return nil }
            lastLensSelection = .now
            capabilities = updated
            return nil
        } catch {
            if lifecycle == .running { self.error = error }
            return error
        }
    }

    public func readExposure() async -> CameraExposure? {
        guard acceptsInput, let current = capabilities else { return nil }
        let exposure = await source.readExposure()
        guard acceptsInput, capabilities == current else { return nil }
        return exposure
    }

    public func changeExposure(_ change: CameraExposure.Change) async {
        guard acceptsInput, let exposure = capabilities?.exposure, exposure.accepts(change) else { return }
        isChangingExposure = true
        defer {
            isChangingExposure = false
            takeWaitingPress()
        }
        do {
            let updated = try await source.changeExposure(change)
            if lifecycle == .running { capabilities = updated }
        } catch {
            if lifecycle == .running { self.error = error }
        }
    }

    /// `point` is 0…1 of the upright frame, top-left origin.
    public func focus(at point: CGPoint) async {
        guard acceptsInput else { return }
        focusPoint = point
        focusReset?.cancel()
        focusReset = Task { [focusIndicatorDuration] in
            try? await Task.sleep(for: focusIndicatorDuration)
            if !Task.isCancelled { focusPoint = nil }
        }
        await source.focusAndExpose(at: point)
    }

    public func cycleFlashMode() {
        guard acceptsInput, let modes = capabilities?.flashModes, modes.count > 1,
            let current = modes.firstIndex(of: flashMode)
        else { return }
        requestedFlashMode = modes[(current + 1) % modes.count]
    }

    /// Camera Control or a volume button: these work while the on-screen shutter can't, so a press waits for a lens or
    /// exposure change and first applies the stop being dialed.
    public func pressHardwareShutter() async {
        guard handlesHardwareShutter, !isCapturing else { return }
        guard !isSelectingLens, !isChangingExposure else {
            hasWaitingPress = true
            return
        }
        if let dialedExposure {
            self.dialedExposure = nil
            await changeExposure(dialedExposure)
            guard error == nil else { return }
        }
        await capture()
    }

    private func takeWaitingPress() {
        guard hasWaitingPress else { return }
        hasWaitingPress = false
        Task { await pressHardwareShutter() }
    }

    public func capture() async {
        guard acceptsInput, let capabilities else { return }
        isCapturing = true
        captureCount += 1
        defer { isCapturing = false }
        let look = recipe.adjustments
        let flashMode = flashMode
        let resolution = capabilities.resolution(for: settings.resolution, flashMode: flashMode)
        let formats = capabilities.formats(for: settings.captureFormat, flashMode: flashMode)
        let pairID = formats.count > 1 ? UUID() : nil
        // Every frame first, so storing one is neither inside a pair's measured gap nor delaying the next frame.
        var captured: [CapturedPhoto] = []
        var captureError: CameraError?
        for (index, format) in formats.enumerated() {
            var photo: CapturedPhoto
            do {
                // Auto may fire on the first frame only: a second flash would light a different scene. Dark frames follow
                // the last frame only, so they never sit inside a pair's measured gap (MOV-158).
                let isLast = index == formats.count - 1
                photo = try await source.capture(
                    resolution, format: format, flashMode: index == 0 ? flashMode : .off,
                    highlightBracket: isLast ? settings.highlightBracket : .off)
            } catch {
                captureError = error
                break
            }
            if let pairID {
                let gap = captured.first.flatMap { photo.moment.pairGap(since: $0.moment) }
                photo.info.pair = CaptureInfo.Pair(id: pairID, index: index, count: formats.count, gapSeconds: gap)
            }
            captured.append(photo)
        }
        if let captureError { self.error = captureError }
        var results: [CaptureResult] = []
        for photo in captured {
            let record: PhotoRecord
            do {
                record = try await store.add(photo, look: look)
            } catch {
                self.error = .saveFailed
                return
            }
            results.append(CaptureResult(photo: record, info: photo.info))
            lastCaptures = results
            captureRecorder?(record.id, photo.info)
            autoSaver.add(record.id)
        }
    }

    /// What decides whether dark frames can be taken, read now (MOV-158); for a debug screen.
    public func darkFrameCapabilities() async -> DarkFrameCapabilities? {
        await source.darkFrameCapabilities()
    }

    public func viewfinderImages(maxDimension: CGFloat) -> AsyncStream<ViewfinderImage> {
        let frames = source.frames()
        let renderer = viewfinderRenderer
        let (images, continuation) = AsyncStream.makeStream(of: ViewfinderImage.self, bufferingPolicy: .bufferingNewest(1))
        let delivery = Task { [weak self] in
            var frameNumber = 0
            for await frame in frames {
                guard let self else { break }
                guard canShow(frame) else { continue }
                let started = ContinuousClock.now
                if let recipeFrames, nextRecipeFrame.map({ frame.receivedAt >= $0 }) ?? true {
                    nextRecipeFrame = frame.receivedAt + Self.recipePreviewInterval
                    recipeFrames.yield(frame)
                }
                let look = viewfinderLook(frameNumber: frameNumber)
                frameNumber += 1
                let image: CGImage
                do {
                    image = try await renderer.viewfinderImage(frame, look, maxDimension: maxDimension)
                } catch {
                    reportViewfinderFailure()
                    continue
                }
                guard canShow(frame) else { continue }
                if recordsViewfinderTiming {
                    let shown = ContinuousClock.now
                    viewfinderTiming.record(render: started.duration(to: shown), shownAt: shown)
                }
                let zoom = capabilities.flatMap { settings in
                    settings.lenses.first { $0.lens == settings.lens && $0.zoomFactor == settings.zoomFactor }
                }
                let shown = ViewfinderImage(image: image, zoom: zoom, camera: capabilities?.camera)
                continuation.yield(shown)
                companionImageStream.yield(shown)
            }
            continuation.finish()
        }
        continuation.onTermination = { _ in delivery.cancel() }
        return images
    }

    /// What `viewfinderImages` shows, for a second display: nothing is rendered again.
    public func companionImages() -> AsyncStream<ViewfinderImage> { companionImageStream.makeStream() }

    private func canShow(_ frame: CameraFrame) -> Bool {
        // Keep the last displayed frame while swapping inputs or rendering an older buffered frame.
        !isSelectingLens && (lastLensSelection.map { frame.receivedAt >= $0 } ?? true)
    }

    public func recipePreviews(for recipes: [Recipe]) -> AsyncStream<[Recipe.ID: CGImage]> {
        let (previews, continuation) = AsyncStream.makeStream(of: [Recipe.ID: CGImage].self, bufferingPolicy: .bufferingNewest(1))
        let distributor = SourceStream<CameraFrame>.frames()
        let frames = distributor.makeStream()
        recipeFrames?.finish()
        recipeFrames = distributor
        nextRecipeFrame = nil
        let renderer = viewfinderRenderer
        let delivery = Task(priority: .utility) { [weak self, weak distributor] in
            defer {
                if let distributor, self?.recipeFrames === distributor { self?.recipeFrames = nil }
                continuation.finish()
            }
            for await frame in frames {
                let batch = try? await renderer.recipePreviews(frame, recipes: recipes)
                guard !Task.isCancelled, let distributor, self?.recipeFrames === distributor else { break }
                if let batch { continuation.yield(batch) }
            }
        }
        continuation.onTermination = { _ in delivery.cancel() }
        return previews
    }

    private func reportViewfinderFailure() {
        guard !hasReportedViewfinderFailure else { return }
        hasReportedViewfinderFailure = true
        error = .unavailable
    }

    /// Artistic: a new grain seed every frame, so grain looks alive rather than fixed on the glass.
    func viewfinderLook(frameNumber: Int) -> Adjustments {
        var look = recipe.adjustments
        look.seed = Double(frameNumber % Adjustments.grainSeedCount)
        return look
    }

    public func attachViewfinder(_ layer: ViewfinderLayer) async {
        await source.attachViewfinder(layer)
    }
}
