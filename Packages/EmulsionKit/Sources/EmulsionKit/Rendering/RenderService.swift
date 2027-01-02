import CoreGraphics
import CoreImage
import EmulsionCore
import Foundation
import ImageIO
import Synchronization

/// All developing and rendering happens off the main actor, through one Renderer. Library
/// renders run on this actor, which caches developed previews so slider moves only re-run the
/// look; viewfinder frames run beside it (`viewfinderImage`), so they never wait behind a library
/// render.
public actor RenderService {
    public static let shared = RenderService()
    private var renderer: Renderer?
    /// The same renderer once `prepareViewfinder` has run, for frames rendered off the actor.
    /// `Renderer` is immutable apart from its `CIContext`s, which are thread-safe.
    private nonisolated let viewfinderRenderer = Mutex<Renderer?>(nil)
    /// One develop per photo and size, with the RAW white balance it was developed at: another
    /// white balance replaces it, so dragging the temperature doesn't fill the cache. A photo that
    /// isn't RAW (no `asShotWhiteBalance`) is never developed again for a white balance. The open
    /// photo develops again from its kept decoder (`openDecoder`); any other reads its file again.
    /// `light` is which of the photo's measured clipped light (`clippedLights`) the preview carries.
    private var previews: [String: (negative: Negative, whiteBalance: CameraWhiteBalance?, light: CarriedLight)] = [:]
    /// Measured at the render's own white balance, or borrowed from another one until it is measured there.
    private enum CarriedLight { case none, own, borrowed }
    /// Least recently used first; the oldest previews are dropped past `previewCacheBytes` or
    /// `maxCachedPreviews`, so library scrolling keeps a dozen thumbnail develops, not 128 MB of them.
    private var lruKeys: [String] = []
    private let maxCachedPreviews = 12
    /// Three editor develops at the cap (2560 × 1920 half-float RGBA is 39 MB) plus the library's thumbnails.
    static let previewCacheBytes = 128 << 20
    /// Editor previews are developed no larger than this: above a phone screen's long edge
    /// (2622 px on iPhone 17 Pro) a larger window only scales it up. 10 × `previewSizeStep`.
    static let maxPreviewDimension: CGFloat = 2560
    /// Preview sizes are rounded up to this step, so resizes (iPhone Duo fold/unfold, Mac
    /// windows) reuse a cached develop instead of decoding the RAW again for every size.
    private static let previewSizeStep: CGFloat = 256
    /// The long edge a request for `requested` pixels is rendered at.
    static func previewDimension(for requested: CGFloat) -> CGFloat {
        (min(requested, maxPreviewDimension) / previewSizeStep).rounded(.up) * previewSizeStep
    }
    /// Each file's exposure anchor, restored from its photo record or measured on its first develop,
    /// so later develops (other sizes, white balances, export, relaunches) skip measuring it while
    /// the file is unchanged. Outside the actor so `PhotoStore` can restore anchors before the first render.
    private nonisolated let exposureAnchors = Mutex<[URL: StoredExposureAnchor]>([:])
    /// Each anchor the service measures, in order, for the photo store to save (MOV-141). One
    /// consumer: the app has one photo store.
    nonisolated let measuredExposureAnchors: AsyncStream<(URL, StoredExposureAnchor)>
    private nonisolated let measuredExposureAnchor: AsyncStream<(URL, StoredExposureAnchor)>.Continuation
    /// The photo open in the editor, set from the main actor before its first render is asked for.
    nonisolated let openPhoto = Mutex<URL?>(nil)
    /// The open photo's RAW decoder, kept so a white balance drag renders each step without
    /// reading or decoding the file again (MOV-137). Only ever one: it holds the file's bytes and
    /// Apple's decode. `maxDimension` is the largest preview asked for so far; smaller ones are
    /// resized from it. A nil decoder records that the open photo isn't RAW, so its file isn't
    /// read to find out again.
    private var openDecoder: (url: URL, maxDimension: CGFloat, decoder: RAWDecoder?)?
    private nonisolated let thumbnails: ThumbnailCache
    private nonisolated let latestRenders: LatestRenderCache
    /// The open photo's measured clipped light and the white balance it was measured at (nil light: measured, none to
    /// use); see docs/ENGINE.md, "Night film".
    private nonisolated let clippedLights = Mutex<[URL: (whiteBalance: CameraWhiteBalance?, light: ClippedLight?)]>([:])
    /// Each open photo's latest measurement until it closes, returned by renders made without it (`refinableImage`).
    private nonisolated let clippedLightMeasurements = Mutex<[URL: (whiteBalance: CameraWhiteBalance?, task: Task<Void, Never>)]>([:])
    /// A white balance change measures again once the control has rested this long, so a drag's steps don't each wait
    /// behind a full-size develop; until then the editor shows the light measured at the last white balance.
    static let clippedLightRemeasureDelay: Duration = .milliseconds(300)
    /// Whether renders use stored highlight energy maps (MOV-158); `AppSettings` keeps it.
    nonisolated let measuredHighlightsSetting = Mutex(false)
    /// Each photo's stored highlight energy map file, registered by the photo store, and the map once read.
    nonisolated let highlightMaps = Mutex(HighlightMaps())
    /// Each cropped photo's size once read from its file's header (`frameDimension`).
    nonisolated let photoSizes = Mutex<[URL: CGSize]>([:])
    /// Per RAW photo with a map, its as-shot white-balance sample and the transforms last used (MOV-158).
    var whiteBalanceFits: [URL: WhiteBalanceFit] = [:]
    /// The open photo's fit queued for when its white balance control rests.
    var queuedWhiteBalanceFit: (url: URL, whiteBalance: CameraWhiteBalance, task: Task<Void, Never>)?
    /// White-balance transforms fitted; for tests.
    var whiteBalanceFitCount = 0

    /// Tests pass one renderer to every service so they don't each start a GPU context
    /// (MOV-127), and caches the system never purges so caching is checkable (MOV-130).
    init(
        renderer: Renderer? = nil, thumbnails: ThumbnailCache = ThumbnailCache(),
        latestRenders: LatestRenderCache = LatestRenderCache()
    ) {
        self.renderer = renderer
        self.thumbnails = thumbnails
        self.latestRenders = latestRenders
        (measuredExposureAnchors, measuredExposureAnchor) = AsyncStream.makeStream()
    }

    /// Ends the photo store's wait for anchors.
    deinit { measuredExposureAnchor.finish() }

    func engine() throws -> Renderer {
        if let renderer { return renderer }
        let new = try Renderer()
        renderer = new
        return new
    }

    /// The preview develop of `url`, cached, with `clippedLight` (the photo's measured one) when given; `measured`:
    /// measured at this white balance, so it never needs attaching again.
    func negative(
        _ url: URL, maxDimension requested: CGFloat, whiteBalance: CameraWhiteBalance?, clippedLight: ClippedLight?,
        measured: Bool
    ) throws -> Negative {
        let maxDimension = Self.previewDimension(for: requested)
        let key = Self.previewKey(url) + "\(Int(maxDimension))"
        let light: CarriedLight = clippedLight == nil ? .none : measured ? .own : .borrowed
        let renderer = try engine()
        if let cached = previews[key], cached.negative.asShotWhiteBalance == nil || cached.whiteBalance == whiteBalance {
            markUsed(key)
            guard let clippedLight, cached.light != .own else { return cached.negative }
            // The measurement arrived after this preview was made: attach it, without rendering the image again.
            let attached = try renderer.attaching(clippedLight, to: cached.negative, atItsWhiteBalance: measured)
            previews[key] = (attached, cached.whiteBalance, light)
            return attached
        }
        let developed =
            try openDecoder(for: url, maxDimension: maxDimension)?.negative(whiteBalance: whiteBalance, longestEdge: maxDimension)
            ?? develop(url, maxDimension: maxDimension, whiteBalance: whiteBalance)
        developCount += 1
        // A RAW develop is already a fitted half-float buffer (MOV-147). Other photos are fitted and rendered
        // into one here, so slider moves don't redo the resize or the JPEG inversion.
        let fitted = try renderer.preview(
            developed, longestEdge: maxDimension, clippedLight: clippedLight, atItsWhiteBalance: measured)
        previewBuildCount += 1
        previews[key] = (fitted, whiteBalance, light)
        markUsed(key)
        while lruKeys.count > maxCachedPreviews || (lruKeys.count > 1 && cachedPreviewBytes > Self.previewCacheBytes) {
            previews[lruKeys.removeFirst()] = nil
        }
        return fitted
    }

    /// The held measured clipped light and whether it was measured at `whiteBalance`, queuing the open photo's
    /// measurement on this actor when it wasn't. Until then a render uses the light held from another white balance.
    private func measuredClippedLight(
        _ url: URL, whiteBalance: CameraWhiteBalance?
    ) -> (light: ClippedLight?, atThisWhiteBalance: Bool) {
        let held = clippedLights.withLock { $0[url] }
        if let held, held.whiteBalance == whiteBalance { return (held.light, true) }
        guard openPhoto.withLock({ $0 }) == url else { return (held?.light ?? nil, false) }
        let queued = clippedLightMeasurements.withLock { $0[url] }
        if let queued, queued.whiteBalance == whiteBalance { return (held?.light ?? nil, false) }
        queued?.task.cancel()
        // Its own job on this actor, after the render that asked for it has been delivered: the renderer's caching
        // context is only ever used from here (MOV-147). The next render waits for it. The first measurement starts
        // at once; one for a new white balance waits for the control to rest (a newer one cancels it).
        let delay = held == nil && queued == nil ? nil : Self.clippedLightRemeasureDelay
        let measurement = Task { [weak self] in
            if let delay { try? await Task.sleep(for: delay) }
            await self?.measureClippedLight(url, whiteBalance: whiteBalance)
        }
        clippedLightMeasurements.withLock { $0[url] = (whiteBalance, measurement) }
        clippedLightMeasurementCount += 1
        return (held?.light ?? nil, false)
    }

    /// Measures `url`'s clipped light from a full-size develop and holds it while the photo is open (a nil value when
    /// it has none, or the develop failed).
    private func measureClippedLight(_ url: URL, whiteBalance: CameraWhiteBalance?) async {
        await clippedLightMeasurementGate?(.beforeDevelop)
        // Closing the photo cancels it: no full-size develop for a photo the editor already left.
        guard !Task.isCancelled else { return }
        let start = ContinuousClock.now
        // One decoder at a time, as in `export`: the next preview develop makes the kept one again. A photo that isn't RAW
        // keeps its marker, so its file isn't read to find that out again.
        if openDecoder?.url == url, openDecoder?.decoder != nil { openDecoder = nil }
        let full = try? develop(url, maxDimension: nil, whiteBalance: whiteBalance)
        await clippedLightMeasurementGate?(.beforeKeeping)
        guard !Task.isCancelled else { return }
        let light = try? full.flatMap { try engine().measureClippedLight(of: $0) }
        lastClippedLightMeasurement = ContinuousClock.now - start
        guard openPhoto.withLock({ $0 }) == url else { return }
        clippedLights.withLock { $0[url] = (whiteBalance, light) }
    }

    /// The measurement of `url`'s clipped light, queued or finished, while the photo is open; for tests.
    nonisolated func clippedLightMeasurement(for url: URL) -> Task<Void, Never>? {
        clippedLightMeasurements.withLock { $0[url]?.task }
    }

    /// The measurement for a render made without the light measured at `whiteBalance` to await, unless that is held
    /// (a measurement that found none included: no clip level, or the develop failed): then there is nothing to refine.
    private nonisolated func pendingClippedLightMeasurement(for url: URL, whiteBalance: CameraWhiteBalance?) -> Task<Void, Never>? {
        clippedLights.withLock { held in held[url].map { $0.whiteBalance == whiteBalance } ?? false }
            ? nil : clippedLightMeasurement(for: url)
    }

    /// Queues the open photo's measurement at `whiteBalance` unless it is held or queued, and returns it to await, for a
    /// render made without it that was found in the cache.
    private func clippedLightRefinement(_ url: URL, whiteBalance: CameraWhiteBalance?) -> Task<Void, Never>? {
        _ = measuredClippedLight(url, whiteBalance: whiteBalance)
        return pendingClippedLightMeasurement(for: url, whiteBalance: whiteBalance)
    }

    /// Whether `url` is the open photo and its light at `whiteBalance` is neither held nor queued: only a render on the
    /// actor can queue it.
    private nonisolated func needsClippedLightMeasurement(_ url: URL, whiteBalance: CameraWhiteBalance?) -> Bool {
        guard openPhoto.withLock({ $0 }) == url else { return false }
        let held = clippedLights.withLock { $0[url].map { $0.whiteBalance == whiteBalance } ?? false }
        return !held && clippedLightMeasurements.withLock { $0[url].map { $0.whiteBalance != whiteBalance } ?? true }
    }

    /// Whether the light measured at `whiteBalance` is held, and isn't none.
    private nonisolated func holdsClippedLight(_ url: URL, whiteBalance: CameraWhiteBalance?) -> Bool {
        clippedLights.withLock { held in held[url].map { $0.whiteBalance == whiteBalance && $0.light != nil } ?? false }
    }

    /// The prefix of every preview cache key of `url`.
    private static func previewKey(_ url: URL) -> String { url.absoluteString + "@" }

    /// Bytes held by the cached develops: half-float RGBA, 8 bytes a pixel.
    var cachedPreviewBytes: Int {
        previews.values.reduce(0) { $0 + Int($1.negative.size.width * $1.negative.size.height) * 8 }
    }

    private func markUsed(_ key: String) {
        lruKeys.removeAll { $0 == key }
        lruKeys.append(key)
    }

    /// A rendered preview, no larger than `maxPreviewDimension`. A thumbnail kept in memory or
    /// on disk returns without waiting for this actor. Throws `CancellationError` if the caller
    /// moved on while it waited its turn or its develop ran, so slider drags don't queue up stale renders.
    /// `tuning` is the lab build's (MOV-179); at approved every cache key is the main app's.
    @concurrent public nonisolated func image(
        _ url: URL, _ adjustments: Adjustments, maxDimension: CGFloat, tuning: LabTuning = .approved
    ) async throws -> CGImage {
        try await refinableImage(url, adjustments, maxDimension: maxDimension, tuning: tuning).image
    }

    /// A rendered preview and, if it was made without the photo's measured clipped light or before the map being
    /// measured for it landed, what to await before rendering it again.
    @concurrent public nonisolated func refinableImage(
        _ url: URL, _ adjustments: Adjustments, maxDimension: CGFloat, tuning: LabTuning = .approved
    ) async throws -> (image: CGImage, refinement: Task<Void, Never>?) {
        let tuning = tuning.effective(for: adjustments)
        let estimate = adjustments.usesClippedHighlightEstimate
        let whiteBalance = adjustments.developWhiteBalance
        let measured = estimate && holdsClippedLight(url, whiteBalance: whiteBalance)
        let mapped = usesMeasuredHighlights(url)
        let thumbnail = ThumbnailCache.Key(
            url, adjustments, maxDimension: maxDimension, measuredClippedLight: measured, measuredHighlights: mapped, tuning: tuning)
        if let thumbnail, !(estimate && !measured && needsClippedLightMeasurement(url, whiteBalance: whiteBalance)),
            let cached = thumbnails.image(thumbnail) ?? thumbnails.storedImage(thumbnail)
        {
            let pendingLight = estimate && !measured ? pendingClippedLightMeasurement(for: url, whiteBalance: whiteBalance) : nil
            return (cached, Self.both(pendingLight, mapped ? nil : pendingHighlightMap(url)))
        }
        let render = try await render(url, adjustments, maxDimension: maxDimension, tuning: tuning)
        if let key = render.thumbnail, render.isNew { thumbnails.store(render.image, key) }
        return (render.image, render.refinement)
    }

    /// The largest render kept as a thumbnail, longest side in pixels.
    public nonisolated static let thumbnailMaxDimension = ThumbnailCache.maxDimension

    /// The priority to ask for a render of this size at: thumbnails below the editor, so the
    /// actor takes a slider step ahead of queued thumbnails. See NOTES.md, "RenderService".
    public nonisolated static func priority(forMaxDimension maxDimension: CGFloat) -> TaskPriority {
        maxDimension <= ThumbnailCache.maxDimension ? .utility : .userInitiated
    }

    /// The render, whether it is new rather than a thumbnail another request kept meanwhile, its thumbnail key
    /// and what to await when it was made without the measured clipped light or a map being measured.
    private func render(
        _ url: URL, _ adjustments: Adjustments, maxDimension: CGFloat, tuning: LabTuning
    ) throws -> (image: CGImage, isNew: Bool, thumbnail: ThumbnailCache.Key?, refinement: Task<Void, Never>?) {
        let estimate = adjustments.usesClippedHighlightEstimate
        let whiteBalance = adjustments.developWhiteBalance
        let held = estimate && holdsClippedLight(url, whiteBalance: whiteBalance)
        let map = rendersMeasuredHighlights ? highlightMap(storedFor: url) : nil
        let pendingMap = map == nil ? pendingHighlightMap(url) : nil
        let heldKey = ThumbnailCache.Key(
            url, adjustments, maxDimension: maxDimension, measuredClippedLight: held, measuredHighlights: map != nil, tuning: tuning)
        if let heldKey, let cached = thumbnails.image(heldKey) {
            let pendingLight = estimate && !held ? clippedLightRefinement(url, whiteBalance: whiteBalance) : nil
            return (cached, false, heldKey, Self.both(pendingLight, pendingMap))
        }
        try Task.checkCancellation()
        let renderer = try engine()
        let preview = try previewNegative(url, adjustments, maxDimension: maxDimension)
        try Task.checkCancellation()
        let carried = try attaching(map, to: preview.negative, of: url, whiteBalance: whiteBalance, defersFit: true)
        let image = try renderer.cgImage(renderer.render(carried.negative, adjustments, tuning: tuning))
        // Light measured or a transform fitted at another white balance stood in: not this edit's thumbnail.
        let thumbnail =
            carried.pendingFit == nil && preview.light != .borrowed
            ? ThumbnailCache.Key(
                url, adjustments, maxDimension: maxDimension, measuredClippedLight: preview.light == .own, measuredHighlights: map != nil,
                tuning: tuning)
            : nil
        if let thumbnail { thumbnails.keep(image, thumbnail) }
        latestRenders.keep(
            image, url, framing: adjustments.framing, maxDimension: maxDimension, measuredHighlights: map != nil, tuning: tuning)
        let pendingLight = preview.atThisWhiteBalance ? nil : pendingClippedLightMeasurement(for: url, whiteBalance: whiteBalance)
        return (image, true, thumbnail, Self.both(Self.both(pendingLight, carried.pendingFit), pendingMap))
    }

    /// The lab build's view of what one effect adds (MOV-179): two renders, never cached, so no other render reads it,
    /// with the photo's highlight map as other renders use it; and what to await before rendering it again, as
    /// `refinableImage` returns it. Film edits only (`Renderer.render(_:_:isolating:...)`).
    func refinableIsolatedImage(
        _ url: URL, _ adjustments: Adjustments, maxDimension: CGFloat, isolating effect: LabIsolatedEffect, gainStops: Double = 0,
        tuning: LabTuning = .approved
    ) throws -> (image: CGImage, refinement: Task<Void, Never>?) {
        try Task.checkCancellation()
        let renderer = try engine()
        let preview = try previewNegative(url, adjustments, maxDimension: maxDimension)
        try Task.checkCancellation()
        let whiteBalance = adjustments.developWhiteBalance
        let map = rendersMeasuredHighlights ? highlightMap(storedFor: url) : nil
        let carried = try attaching(map, to: preview.negative, of: url, whiteBalance: whiteBalance, defersFit: true)
        let image = try renderer.cgImage(
            renderer.render(
                carried.negative, adjustments, isolating: effect, gainStops: gainStops, tuning: tuning.effective(for: adjustments)))
        isolatedRenderCount += 1
        let pendingLight = preview.atThisWhiteBalance ? nil : pendingClippedLightMeasurement(for: url, whiteBalance: whiteBalance)
        return (image, Self.both(Self.both(pendingLight, carried.pendingFit), map == nil ? pendingHighlightMap(url) : nil))
    }

    /// The preview develop a render of `adjustments` reads: at its white balance and, when it uses the clipped-highlight
    /// estimate, with the measured clipped light if held (queuing the measurement when it wasn't measured at this white
    /// balance).
    private func previewNegative(
        _ url: URL, _ adjustments: Adjustments, maxDimension: CGFloat
    ) throws -> (negative: Negative, light: CarriedLight, atThisWhiteBalance: Bool) {
        let whiteBalance = adjustments.developWhiteBalance
        let clippedLight =
            adjustments.usesClippedHighlightEstimate
            ? measuredClippedLight(url, whiteBalance: whiteBalance) : (light: nil, atThisWhiteBalance: true)
        // Closing clears the light before `release` runs, and a measurement can fail: no cached preview keeps it then.
        if adjustments.usesClippedHighlightEstimate, clippedLight.light == nil { dropPreviewsCarryingLight(url) }
        let light: CarriedLight = clippedLight.light == nil ? .none : clippedLight.atThisWhiteBalance ? .own : .borrowed
        let negative = try negative(
            url, maxDimension: frameDimension(for: maxDimension, of: url, adjustments.framing), whiteBalance: whiteBalance,
            clippedLight: clippedLight.light, measured: light == .own)
        return (negative, light, clippedLight.atThisWhiteBalance)
    }

    /// The last editor-sized film render of this photo without a framing, whatever its edit or size: a stand-in while a
    /// rebuilt view renders again. Never an original. Safe to call from the main actor.
    public nonisolated func latestRender(_ url: URL) -> CGImage? {
        latestRenders.image(url, framing: Framing(), measuredHighlights: usesMeasuredHighlights(url))
    }

    /// `latestRender(_:)` framed as `adjustments` are, for the lab's `tuning` (MOV-179), keyed as the render of `adjustments` stored it
    /// (`LabTuning.effective(for:)`: a digicam edit's is approved).
    public nonisolated func latestRender(_ url: URL, _ adjustments: Adjustments, tuning: LabTuning) -> CGImage? {
        latestRenders.image(
            url, framing: adjustments.framing, measuredHighlights: usesMeasuredHighlights(url), tuning: tuning.effective(for: adjustments))
    }

    /// A thumbnail already rendered with exactly this edit, if it's still in memory. Safe to
    /// call from the main actor: it hashes the edit and looks the image up, never reading a file.
    public nonisolated func cachedThumbnail(
        _ url: URL, _ adjustments: Adjustments, maxDimension: CGFloat, tuning: LabTuning = .approved
    ) -> CGImage? {
        let measured = adjustments.usesClippedHighlightEstimate && holdsClippedLight(url, whiteBalance: adjustments.developWhiteBalance)
        return ThumbnailCache.Key(
            url, adjustments, maxDimension: maxDimension, measuredClippedLight: measured,
            measuredHighlights: usesMeasuredHighlights(url), tuning: tuning.effective(for: adjustments)
        ).flatMap(thumbnails.image)
    }

    /// The original photo as the camera or app delivered it, without the film process: the
    /// "before" in before/after, framed as the edit is. RAW files show their embedded preview when they have one.
    /// Touches no actor state, so it runs off both this actor and the caller's: it never
    /// waits behind a queued film render, and never decodes on the main actor.
    @concurrent public nonisolated func original(
        _ url: URL, framing: Framing = Framing(), maxDimension: CGFloat
    ) async throws -> CGImage {
        try Task.checkCancellation()
        let frameDimension = min(frameDimension(for: maxDimension, of: url, framing), Self.maxPreviewDimension)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(frameDimension.rounded(.up)),
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
            let framed = framing.applied(to: image)
        else { throw EmulsionError.unsupportedPhoto }
        return framed
    }

    /// A viewfinder frame, upright and fitted within `maxDimension`, with the film look.
    ///
    /// It previews the RAW render; it isn't the same develop. The camera's processed,
    /// display-referred video frame gets an approximate preview of the scene estimate
    /// (`Developer.viewfinderNegative(from:)`), which is printed absolutely, like a RAW capture;
    /// the saved photo is developed from RAW by `Developer`. After that both run the identical
    /// look. Differences come from Apple's video processing (tone mapping, white balance, noise
    /// reduction, highlight clipping) and are unmeasured until device testing (MOV-121).
    /// Each frame is read back into a CGImage; zero-copy Metal presentation is MOV-12.
    /// Runs off this actor, so it never queues behind a library render.
    @concurrent public nonisolated func viewfinderImage(
        _ frame: CameraFrame, _ adjustments: Adjustments, maxDimension: CGFloat
    ) async throws -> CGImage {
        let renderer = try await preparedViewfinderRenderer()
        let negative = renderer.developer.viewfinderNegative(from: Self.fitted(frame.uprightImage, maxDimension: maxDimension))
        return try renderer.viewfinderImage(negative, adjustments)
    }

    @concurrent nonisolated func recipePreviews(_ frame: CameraFrame, recipes: [Recipe]) async throws -> [Recipe.ID: CGImage] {
        // The recipe tray shows small moving swatches, so render them at a lower resolution.
        let thumbnailSize: CGFloat = 216
        let renderer = try await preparedViewfinderRenderer()
        let negative = renderer.developer.viewfinderNegative(from: Self.fitted(frame.uprightImage, maxDimension: thumbnailSize))
        var images: [Recipe.ID: CGImage] = [:]
        for recipe in recipes {
            try Task.checkCancellation()
            var look = recipe.adjustments
            // Small swatches show the color and tone of the look without the full-resolution texture passes.
            look.grain = 0
            if look.process == .film { look.halation = 0 }
            images[recipe.id] = try? renderer.viewfinderImage(negative, look)
        }
        return images
    }

    /// Loads the renderer and samples the viewfinder's preview inverse, so the first frame
    /// doesn't wait for either.
    /// Off the actor once that's done, so returning to the camera doesn't wait for an export.
    public nonisolated func prepareViewfinder() async throws {
        if viewfinderRenderer.withLock({ $0 == nil }) { try await makeViewfinderRenderer() }
    }

    private func makeViewfinderRenderer() throws {
        let renderer = try engine()
        let pixel = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 1, height: 1))
        _ = renderer.developer.viewfinderNegative(from: pixel)
        viewfinderRenderer.withLock { $0 = renderer }
    }

    private nonisolated func preparedViewfinderRenderer() async throws -> Renderer {
        if let renderer = viewfinderRenderer.withLock({ $0 }) { return renderer }
        try await prepareViewfinder()
        guard let renderer = viewfinderRenderer.withLock({ $0 }) else { throw EmulsionError.renderFailed }
        return renderer
    }

    /// The image moved to the origin and scaled down to fit within `maxDimension`. A plain affine
    /// scale, not Lanczos like `Renderer.resized`: cheaper, for the 30 fps path.
    private static func fitted(_ image: CIImage, maxDimension: CGFloat) -> CIImage {
        let atOrigin = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
        let scale = min(1, maxDimension / max(atOrigin.extent.width, atOrigin.extent.height))
        let fitted = atOrigin.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        // Floored from the exact scaled size, as `Renderer.resized` does: no partly covered edge
        // row or column (the transformed extent itself is already rounded outward).
        let size = CGSize(width: (atOrigin.extent.width * scale).rounded(.down), height: (atOrigin.extent.height * scale).rounded(.down))
        return fitted.cropped(to: CGRect(origin: .zero, size: size))
    }

    /// Full-resolution develop and encode, look baked in. Runs on this actor, so its full-size RAW
    /// decode never overlaps a preview's; see Packages/EmulsionKit/NOTES.md, "RenderService". Keeps the
    /// original's capture date and camera data, and its location only with `includeLocation` (MOV-91). The lab
    /// build passes its `tuning` and its settings as the Exif user `comment` (MOV-179).
    public func export(
        _ url: URL,
        _ adjustments: Adjustments,
        format: Renderer.ExportFormat,
        tuning: LabTuning = .approved,
        comment: String? = nil,
        includeLocation: Bool = false
    ) throws -> Data {
        let negative = try fullSizeNegative(url, adjustments)
        try Task.checkCancellation()
        return try engine().export(
            engine().render(negative, adjustments, intent: .export, tuning: tuning.effective(for: adjustments)),
            format: format, comment: comment,
            metadata: ExportMetadata(contentsOf: url, includingLocation: includeLocation))
    }

    /// The full-resolution simulated negative as a Cineon log DPX (`Renderer.negativeDPX`, MOV-183).
    public func negativeDPX(_ url: URL, _ adjustments: Adjustments) throws -> Data {
        try engine().negativeDPX(fullSizeNegative(url, adjustments), adjustments)
    }

    /// The print that turns `negativeDPX` into the look, as a `.cube` file (`Renderer.printLUT`).
    public func printLUT(_ adjustments: Adjustments) throws -> Data {
        try engine().printLUT(adjustments)
    }

    /// The photo developed at full size, with its measured highlights when renders use them.
    private func fullSizeNegative(_ url: URL, _ adjustments: Adjustments) throws -> Negative {
        try Task.checkCancellation()
        // The full-size decode isn't held beside the editor's own, whichever photo that is (auto-saved captures develop
        // while another is open): the next preview develop makes that decoder again.
        openDecoder = nil
        let full = try develop(url, maxDimension: nil, whiteBalance: adjustments.developWhiteBalance)
        try Task.checkCancellation()
        let map = rendersMeasuredHighlights ? highlightMap(storedFor: url) : nil
        return try attaching(map, to: full, of: url, whiteBalance: adjustments.developWhiteBalance, defersFit: false).negative
    }

    /// Reads and develops the file with its exposure anchor; the anchor is measured as shot, so
    /// a white balance change reuses it.
    private func develop(_ url: URL, maxDimension: CGFloat?, whiteBalance: CameraWhiteBalance?) throws -> Negative {
        let known = knownExposureAnchor(url)
        let developed = try engine().developer.develop(
            Self.contents(of: url), maxDimension: maxDimension, whiteBalance: whiteBalance, exposureAnchorStops: known)
        fileReadCount += 1
        // Only RAW has an anchor (non-RAW develops report no as-shot white balance).
        if known == nil, developed.asShotWhiteBalance != nil { remember(developed.exposureAnchorStops, for: url) }
        return developed
    }

    /// The open photo's decoder, large enough for `maxDimension`: the kept one, or a new one made
    /// by reading the file. Nil when `url` isn't the open photo or isn't RAW. A kept decoder that
    /// is too small or no longer the open photo's is released first, so two are never kept.
    private func openDecoder(for url: URL, maxDimension: CGFloat) throws -> RAWDecoder? {
        let open = openPhoto.withLock { $0 }
        if let kept = openDecoder, kept.url != open || (kept.url == url && kept.maxDimension < maxDimension) { openDecoder = nil }
        guard open == url else { return nil }
        if let kept = openDecoder { return kept.decoder }
        let known = knownExposureAnchor(url)
        let decoder = try engine().developer.rawDecoder(Self.contents(of: url), maxDimension: maxDimension, exposureAnchorStops: known)
        fileReadCount += 1
        openDecoder = (url, decoder == nil ? .infinity : maxDimension, decoder)
        if let decoder, known == nil { remember(decoder.exposureAnchorStops, for: url) }
        return decoder
    }

    /// The anchor known for the file as it is now (restored or measured), or nil to measure it.
    func knownExposureAnchor(_ url: URL) -> Double? {
        let source = FileIdentity(url)
        return exposureAnchors.withLock { $0[url] }.flatMap { $0.source == source ? $0.stops : nil }
    }

    /// Remembers a measured anchor and reports it for the photo store to save (MOV-141).
    private func remember(_ stops: Double, for url: URL) {
        guard let source = FileIdentity(url) else { return }
        exposureAnchorMeasurements += 1
        let anchor = StoredExposureAnchor(stops: stops, source: source)
        exposureAnchors.withLock { $0[url] = anchor }
        measuredExposureAnchor.yield((url, anchor))
    }

    /// The file's bytes, mapped where that's safe: a kept decoder holds them for as long as the
    /// editor is open, and mapped pages can be dropped and read back instead of staying in memory.
    static func contents(of url: URL) throws -> Data {
        try Data(contentsOf: url, options: .mappedIfSafe)
    }

    /// Develops `url` with a saved anchor instead of measuring it, while the file still matches.
    nonisolated func restoreExposureAnchor(_ anchor: StoredExposureAnchor, for url: URL) {
        exposureAnchors.withLock { $0[url] = anchor }
    }

    /// Marks the photo open in the editor: its RAW decoder is kept from its next develop, so
    /// white balance changes render without decoding the file again. One photo at a time; the
    /// last one's decoder is released at the next develop. Call before asking for its first render.
    public nonisolated func open(_ url: URL) {
        openPhoto.withLock { $0 = url }
    }

    /// The photo's editor went away: its kept RAW decoder is released, unless the photo was
    /// opened again meanwhile. The returned task finishes once it is.
    @discardableResult public nonisolated func close(_ url: URL) -> Task<Void, Never> {
        openPhoto.withLock { if $0 == url { $0 = nil } }
        clippedLights.withLock { $0[url] = nil }
        clippedLightMeasurements.withLock { measurements in
            measurements[url]?.task.cancel()
            measurements[url] = nil
        }
        return Task { await release(url) }
    }

    /// Releases a closed photo's decoder, and its previews that carry measured clipped light it no longer holds.
    private func release(_ url: URL) async {
        await releaseGate?()
        if openDecoder?.url != openPhoto.withLock({ $0 }) { openDecoder = nil }
        guard openPhoto.withLock({ $0 }) != url else { return }
        cancelQueuedWhiteBalanceFit(url)
        dropPreviewsCarryingLight(url)
    }

    private func dropPreviewsCarryingLight(_ url: URL) {
        for (key, entry) in previews where entry.light != .none && key.hasPrefix(Self.previewKey(url)) {
            previews[key] = nil
            lruKeys.removeAll { $0 == key }
        }
    }

    /// The white balance a RAW photo was shot at, read from the file without developing it; nil
    /// when it isn't RAW or can't be read. Runs off this actor, so it never waits behind a render.
    @concurrent public nonisolated func asShotWhiteBalance(_ url: URL) async -> CameraWhiteBalance? {
        (try? Self.contents(of: url)).flatMap(Developer.asShotWhiteBalance(of:))
    }

    /// Drops every cached preview, the exposure anchor and a kept decoder of a photo (after it's
    /// deleted or its source changes).
    public func forget(_ url: URL) {
        exposureAnchors.withLock { $0[url] = nil }
        if openDecoder?.url == url { openDecoder = nil }
        let prefix = Self.previewKey(url)
        clippedLights.withLock { $0[url] = nil }
        highlightMaps.withLock { $0[url] = nil }
        photoSizes.withLock { $0[url] = nil }
        forgetWhiteBalanceFits(url)
        for key in previews.keys where key.hasPrefix(prefix) { previews[key] = nil }
        lruKeys.removeAll { $0.hasPrefix(prefix) }
        thumbnails.remove(url)
        latestRenders.remove(url)
    }

    /// The photo marked open; for tests.
    nonisolated var openPhotoURL: URL? { openPhoto.withLock { $0 } }
    /// Whether the photo's measured clipped light is held; for tests.
    nonisolated func hasMeasuredClippedLight(_ url: URL) -> Bool { clippedLights.withLock { $0[url]?.light } != nil }
    /// Previews built (develop, resize, materialize), not cache hits; for tests.
    private(set) var previewBuildCount = 0
    /// Clipped-light measurements started; for tests.
    private(set) var clippedLightMeasurementCount = 0
    /// Where a measurement waits for `clippedLightMeasurementGate`; for tests.
    enum ClippedLightMeasurementStage: Sendable { case beforeDevelop, beforeKeeping }
    /// Awaited by every clipped-light measurement at each stage, so a test can hold it there; nil (no wait) in the app.
    private(set) var clippedLightMeasurementGate: (@Sendable (ClippedLightMeasurementStage) async -> Void)?
    /// Awaited by a closed photo's release before it looks at what is open, so a test can reopen the photo first; nil
    /// (no wait) in the app.
    private(set) var releaseGate: (@Sendable () async -> Void)?
    func setReleaseGate(_ gate: (@Sendable () async -> Void)?) { releaseGate = gate }
    func setClippedLightMeasurementGate(_ gate: (@Sendable (ClippedLightMeasurementStage) async -> Void)?) {
        clippedLightMeasurementGate = gate
    }
    /// Awaited by a queued white balance fit in place of the rest delay, so a test decides when the control has rested
    /// instead of racing the clock; nil (the delay) in the app.
    private(set) var whiteBalanceFitGate: (@Sendable () async -> Void)?
    func setWhiteBalanceFitGate(_ gate: (@Sendable () async -> Void)?) { whiteBalanceFitGate = gate }
    /// How long the last clipped-light measurement took; for the slider probe.
    private(set) var lastClippedLightMeasurement: Duration = .zero
    /// Cache keys, least recently used first; for tests.
    var cachedPreviewKeys: [String] { lruKeys }
    /// Previews developed so far, cache misses; for tests.
    private(set) var developCount = 0
    /// One-effect views rendered (`refinableIsolatedImage`), each a new render; for tests.
    private(set) var isolatedRenderCount = 0
    /// Times a file was read to develop a preview or an export, or to make a decoder; for tests.
    private(set) var fileReadCount = 0
    /// The photo whose RAW decoder is kept; for tests.
    var keptDecoderURL: URL? { openDecoder?.decoder == nil ? nil : openDecoder?.url }
    /// RAW develops that had no anchor to reuse and measured one; for tests.
    private(set) var exposureAnchorMeasurements = 0
    /// The file's remembered exposure anchor; for tests.
    nonisolated func exposureAnchor(_ url: URL) -> Double? { exposureAnchors.withLock { $0[url]?.stops } }
}
