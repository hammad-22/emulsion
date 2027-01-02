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
    /// Whether the latest press still holds the shutter: the camera can't take another photo yet.
    public var isCapturing: Bool { pressHoldingShutter != nil }
    private var pressHoldingShutter: Int?
    /// Presses the camera still owes photos, which may be more than the one holding the shutter.
    private var pressesInFlight: Set<Int> = []
    private(set) var buffer: CaptureBuffer
    /// Photos taken, or being taken, that aren't in the library yet.
    public var unsavedPhotoCount: Int { buffer.photoCount }
    /// The newest press; each waits for the one before it to be stored, so the library keeps their order.
    @ObservationIgnored private var latestPress: Task<Void, Never>?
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
    /// For changes to the camera itself, which wait until no photo is in flight.
    public var acceptsInput: Bool { isReady && pressesInFlight.isEmpty }
    /// Sooner than `acceptsInput`: the next photo can be taken while earlier ones are processed and saved.
    public var acceptsShutter: Bool { isReady && !isCapturing && buffer.hasRoom(for: expectedBytesOfNextPress) }
    private var isReady: Bool { status == .running && !isSelectingLens && !isChangingExposure }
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
    /// For each press in flight, up to three; one the camera hasn't answered by then no longer holds anything up.
    @ObservationIgnored var photoTimeout: Duration = .seconds(20)

    public convenience init(source: any CameraSource, store: PhotoStore, settings: AppSettings) {
        self.init(source: source, store: store, settings: settings, viewfinderRenderer: store.renderService)
    }

    init(
        source: any CameraSource, store: PhotoStore, settings: AppSettings, viewfinderRenderer: any CameraViewfinderRendering,
        autoSaver: CaptureAutoSaver? = nil, buffer: CaptureBuffer = CaptureBuffer()
    ) {
        self.buffer = buffer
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
            await stopSource()
            return
        }
        do {
            capabilities = try result.get()
            lifecycle = .running
            if hasFailedWhileStarting { handle(.failed) }
        } catch {
            lifecycle = Status(startFailure: error)
            if lifecycle == .unavailable { report(error) }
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
        await stopSource()
    }

    /// Stopping the session under a photo would lose it, so this waits for those in flight. Unless the camera was started
    /// again meanwhile: that start needs the source running.
    private func stopSource() async {
        // Its own task, so canceling the caller, as when the person comes straight back, doesn't cut the wait short.
        await Task {
            for await isIdle in Observations({ self.pressesInFlight.isEmpty }) where isIdle { break }
        }.value
        guard lifecycle != .starting, lifecycle != .running else { return }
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
            if lifecycle == .running { report(error) }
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
            if lifecycle == .running { report(error) }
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
        guard handlesHardwareShutter, !isCapturing, buffer.hasRoom(for: expectedBytesOfNextPress) else { return }
        guard !isSelectingLens, !isChangingExposure else {
            hasWaitingPress = true
            return
        }
        if let dialedExposure {
            // The exposure can't change under a photo in flight.
            guard acceptsInput else {
                hasWaitingPress = true
                return
            }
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

    private struct Shot {
        let look: Adjustments
        let flashMode: CameraFlashMode
        let resolution: AppSettings.Resolution
        let formats: [RAWFormat]
        let highlightBracket: HighlightBracket
    }

    private func nextShot(_ capabilities: CameraCapabilities) -> Shot {
        let flashMode = flashMode
        return Shot(
            look: recipe.adjustments, flashMode: flashMode,
            resolution: capabilities.resolution(for: settings.resolution, flashMode: flashMode),
            formats: capabilities.formats(for: settings.captureFormat, flashMode: flashMode), highlightBracket: settings.highlightBracket)
    }

    private var expectedBytesOfNextPress: Int {
        guard let capabilities else { return 0 }
        let shot = nextShot(capabilities)
        return CaptureBuffer.expectedBytes(shot.resolution, frames: shot.formats.count)
    }

    /// Returns once this press's photos are stored; the shutter is free again sooner (`acceptsShutter`).
    public func capture() async {
        guard acceptsShutter, let capabilities else { return }
        let shot = nextShot(capabilities)
        captureCount += 1
        let press = captureCount
        pressHoldingShutter = press
        pressesInFlight.insert(press)
        buffer.reserve(
            CaptureBuffer.expectedBytes(shot.resolution, frames: shot.formats.count), photos: shot.formats.count, for: press)
        let earlierPress = latestPress
        // The camera may still be processing earlier presses first; capped, since `stop` waits this long.
        let timeout = photoTimeout * min(pressesInFlight.count, 3)
        let task = Task {
            let delivery = Task { await takePhotos(shot, press: press) }
            let photos = await DarkFrameDeadline.result(within: timeout) { await delivery.value }
            buffer.fill(press, with: photos ?? [])
            releaseShutter(from: press)
            pressesInFlight.remove(press)
            if pressesInFlight.isEmpty { takeWaitingPress() }
            if photos == nil {
                report(.captureFailed)
                storeLate(delivery, look: shot.look, press: press)
            }
            await earlierPress?.value
            await storePhotos(photos ?? [], look: shot.look, press: press)
        }
        latestPress = task
        await task.value
    }

    /// Photos that arrive after all are kept, out of order.
    private func storeLate(_ delivery: Task<[CapturedPhoto], Never>, look: Adjustments, press: Int) {
        Task {
            let photos = await delivery.value
            buffer.fill(press, with: photos)
            await storePhotos(photos, look: look, press: press)
        }
    }

    private func releaseShutter(from press: Int) {
        if pressHoldingShutter == press { pressHoldingShutter = nil }
    }

    /// Every frame first, so storing one is neither inside a pair's measured gap nor delaying the next frame.
    private func takePhotos(_ shot: Shot, press: Int) async -> [CapturedPhoto] {
        let pairID = shot.formats.count > 1 ? UUID() : nil
        var photos: [CapturedPhoto] = []
        for (index, format) in shot.formats.enumerated() {
            // Given up on: a later frame would be a photo nobody asked for.
            guard pressesInFlight.contains(press) else { break }
            let isLast = index == shot.formats.count - 1
            var photo: CapturedPhoto
            do {
                // Auto may fire on the first frame only: a second flash would light a different scene. Dark frames follow
                // the last frame only, so they never sit inside a pair's measured gap (MOV-158).
                photo = try await source.capture(
                    shot.resolution, format: format, flashMode: index == 0 ? shot.flashMode : .off,
                    highlightBracket: isLast ? shot.highlightBracket : .off
                ) { [weak self] in
                    guard isLast else { return }
                    Task { @MainActor in self?.releaseShutter(from: press) }
                }
            } catch {
                if pressesInFlight.contains(press) { report(error) }
                break
            }
            if let pairID {
                let gap = photos.first.flatMap { photo.moment.pairGap(since: $0.moment) }
                photo.info.pair = CaptureInfo.Pair(id: pairID, index: index, count: shot.formats.count, gapSeconds: gap)
            }
            photos.append(photo)
        }
        return photos
    }

    private func storePhotos(_ photos: [CapturedPhoto], look: Adjustments, press: Int) async {
        var results: [CaptureResult] = []
        for photo in photos {
            defer { buffer.removePhoto(ofSize: photo.byteCount, from: press) }
            do {
                let record = try await store.add(photo, look: look)
                results.append(CaptureResult(photo: record, info: photo.info))
                lastCaptures = results
                captureRecorder?(record.id, photo.info)
                autoSaver.add(record.id)
            } catch {
                report(.saveFailed(count: 1))
            }
        }
    }

    /// Photos that couldn't be saved are counted until the person has seen it; nothing else may hide that message.
    private func report(_ error: CameraError) {
        switch (self.error, error) {
        case (.saveFailed(let earlier), .saveFailed(let count)): self.error = .saveFailed(count: earlier + count)
        case (.saveFailed, _): break
        default: self.error = error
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
        // Stopped, perhaps by leaving the app, where iOS refuses GPU work.
        guard !hasReportedViewfinderFailure, lifecycle != .idle else { return }
        hasReportedViewfinderFailure = true
        report(.unavailable)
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
