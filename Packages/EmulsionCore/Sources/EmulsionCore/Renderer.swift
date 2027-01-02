import CoreImage
import CoreVideo
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Renders a Negative with the Emulsion look and the user's adjustments, through the film process
/// or the digicam process (`Renderer+Digicam.swift`). One instance per render actor; previews and
/// exports run the same graph, with spatial effects sized relative to the image so they agree
/// across resolutions.
///
/// `@unchecked Sendable`: every stored property is a `let`. `CIContext` is thread-safe (Apple:
/// CIContext.h), and the loaded `CIColorKernel`s are only read.
public final class Renderer: @unchecked Sendable {
    public static let outputSpace = CGColorSpace(name: CGColorSpace.displayP3)!
    /// Core Image working space: extended linear sRGB, half float.
    static let workingSpace = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
    let kernels: Kernels
    let digicamKernels: DigicamKernels
    public let developer: Developer
    /// `Halation.maxReturn` of renders with a measured highlight energy map: `Halation.measuredMaxReturn`, another value
    /// only to sweep it in tests (MOV-158).
    let measuredMaxReturn: Double
    /// For every render but viewfinder frames and full-size RAW decodes (`fullSizeDecodeContextOptions`). It caches
    /// intermediates because a RAW decode comes back with corrupted tiles from a context that doesn't (MOV-147,
    /// docs/ENGINE.md). Each render clears the caches after itself.
    let context: CIContext
    /// Viewfinder frames only (`viewfinderImage`), which hold no RAW decode, so they skip the
    /// caching context's per-frame cache write and clear (+0.8 ms per 1600 px frame, Mac).
    private let viewfinderContext: CIContext
    static var contextOptions: [CIContextOption: Any] {
        [
            .workingColorSpace: workingSpace, .workingFormat: CIFormat.RGBAh, .outputColorSpace: outputSpace,
            .cacheIntermediates: true,
        ]
    }
    /// A full-size RAW decode's own context. The memory target is in megabytes; iOS's default is 256 (WWDC26, session
    /// 305). 128 was chosen on a Mac, not yet measured on an iPhone (MOV-228).
    static var fullSizeDecodeContextOptions: [CIContextOption: Any] {
        contextOptions.merging([.memoryTarget: 128]) { $1 }
    }

    public convenience init() throws { try self.init(measuredMaxReturn: Halation.measuredMaxReturn) }

    init(measuredMaxReturn: Double) throws {
        self.measuredMaxReturn = measuredMaxReturn
        let library = try Kernels.library()
        kernels = try Kernels(library: library)
        digicamKernels = try DigicamKernels(library: library)
        context = CIContext(options: Self.contextOptions)
        viewfinderContext = CIContext(options: Self.contextOptions.merging([.cacheIntermediates: false]) { $1 })
        developer = Developer(kernels: kernels, context: context)
    }

    /// Scene light → display light (in the working space), look applied. Display-referred
    /// negatives are printed relative to the photo they were developed from. The digicam process
    /// crops to 4:3, caps the size at its sensor's and compresses exports (`renderDigicam`); the film
    /// process renders previews and exports alike, but for the grain of a preview smaller than its photo
    /// (`Negative.photoLongEdge`). `tuning` is the lab build's (MOV-179), for the film process only; at `LabTuning.approved`
    /// the render is the same. The photo's framing comes last (`Framing`).
    public func render(
        _ negative: Negative, _ adjustments: Adjustments, intent: RenderIntent = .preview, tuning: LabTuning = .approved
    ) throws -> CIImage {
        let a = adjustments.clamped()
        let picture: CIImage
        switch a.process {
        case .film: picture = try renderFilm(negative, a, model: a.model, tuning: tuning.effective(for: a))
        case .digicam: picture = try renderDigicam(negative, a, intent: intent)
        }
        return Self.framed(picture, a.framing)
    }

    /// `model` is the edit's film system, or one no edit can pick yet (black-and-white film, MOV-222).
    func renderFilm(_ negative: Negative, _ edit: Adjustments, model: FilmModel, tuning: LabTuning = .approved) throws -> CIImage {
        let a = model.isMonochrome ? edit.withoutColorControls : edit
        let extent = negative.image.extent
        let (exposure, glow) = try exposedFilm(negative, a, model: model, tuning: tuning.halation)
        var image = try filmPrint(negative, exposure: exposure, glow: glow, a, model: model, tuning: tuning.halation)
        if a.scanToning > 0 {
            image = try kernels.scanToned(image, amount: a.scanToning)
        }
        if a.highlights != 0 || a.shadows != 0 {
            image = try kernels.applyLocalTone(image, shadows: a.shadows, highlights: a.highlights)
        }
        if a.grain > 0 {
            image = try kernels.printGrain(
                image, photoLongEdge: negative.photoLongEdge, amount: a.grain, seed: a.seed, tuning: tuning.grain.onFilm(model))
        }
        return image.cropped(to: extent)
    }

    /// What the film is exposed to: the scene light and its halation glow, nil with halation off.
    func exposedFilm(
        _ negative: Negative, _ a: Adjustments, model: FilmModel, tuning: HalationTuning = .approved
    ) throws -> (exposure: Exposure, glow: CIImage?) {
        let measured = try measuredHighlights(of: negative, a)
        var exposure = try exposure(of: negative, measured: measured, a, model: model)
        // Core Image keeps a computed scene (a leak, true light) in half float when the film and the glow both read it,
        // but computes it in float for the film alone. An intermediate keeps a render with a kept glow bit-identical.
        if a.halation > 0, negative.glowCache != nil, exposure.light !== negative.image {
            exposure.light = exposure.light.insertingIntermediate(cache: true)
        }
        // Halation acts inside the film kernels, on layer exposure (see `Halation`); grain on the finished picture
        // (`Kernels.printGrain`).
        let glow =
            a.halation > 0
            ? try halationGlow(negative, scene: exposure.light, measured: measured, a, model: model, tuning: tuning) : nil
        return (exposure, glow)
    }

    /// The scene light the negative is exposed to: the developed light, or with a measured highlight energy map its true
    /// light (MOV-158), color-mixed, plus a light leak, if any (docs/ENGINE.md, "Exposed scene").
    func exposedScene(_ negative: Negative, _ a: Adjustments) throws -> CIImage {
        try exposure(of: negative, measured: measuredHighlights(of: negative, a), a, model: a.model).light
    }

    /// The scene light with the light leak, and as it was before it (color-mixed).
    typealias Exposure = (light: CIImage, unleaked: CIImage)

    private func exposure(of negative: Negative, measured: MeasuredHighlights?, _ a: Adjustments, model: FilmModel) throws -> Exposure {
        let light = try measured.map(kernels.trueLight) ?? kernels.colorMixed(negative.image, a.colorMixer)
        guard a.lightLeak > 0 else { return (light, light) }
        return (try kernels.lightLeaked(light, model: model, amount: a.lightLeak, variation: a.lightLeakVariation), light)
    }

    /// The film kernels: `negative` printed under clamped adjustments `a` with their stock, with the halation `glow`
    /// (`Kernels.halationGlow`) over its extent. Without it, the variants without the glow sampler and halation
    /// arguments (`filmSystemPlain`, `filmSystemRelativePlain`) run. `exposure` is the scene light under `a` when the
    /// caller has it. A display-referred photo with a light leak has its own kernel, so renders without a leak are unchanged.
    func filmPrint(
        _ negative: Negative, exposure: Exposure? = nil, glow: CIImage?, _ a: Adjustments, model: FilmModel? = nil,
        tuning: HalationTuning = .approved
    ) throws -> CIImage {
        var model = model ?? a.model
        let (scene, unleaked) =
            try exposure ?? self.exposure(of: negative, measured: measuredHighlights(of: negative, a), a, model: model)
        model = try settingFlare(of: model, for: scene, contract: negative.contract, a)
        let extent = scene.extent
        func halation(_ amount: Double) -> [CIVector] {
            Halation.kernelArguments(
                for: model, amount: amount, backing: a.backing, maxReturn: maxReturn(for: negative, a), tuning: tuning)
        }
        // A finished photo's scene estimate is printed like any scene: relative to itself it would keep its colors.
        if model.isMonochrome {
            return try kernels.monochromePrint(scene, on: model, a, halation: glow.map { ($0, halation(a.halation)[0].x) })
        }
        let film = a.filmArguments(on: model)
        let print = try kernels.printing(on: model)
        // A finished picture is printed relative to itself: zero edits reproduce it up to the
        // output gamut fit (chroma above 85% of the P3 boundary is compressed). Its scene estimate is made with the
        // standard stock (`Developer.sceneFromDisplay`), so another stock reproduces it only approximately.
        let relative = negative.contract == .displayReferred
        let ends = relative ? model.relativeArguments : []
        if relative, a.lightLeak > 0 {
            return try kernels.run(
                print.filmSystemRelativeLeaked, extent,
                [scene, negative.image, unleaked, glow ?? CIImage(color: .clear)] + film + ends
                    + halation(glow == nil ? 0 : a.halation))
        }
        guard let glow else {
            return try kernels.run(
                relative ? print.filmSystemRelativePlain : print.filmSystemPlain, extent,
                (relative ? [scene, negative.image] : [scene]) + film + ends)
        }
        return try kernels.run(
            relative ? print.filmSystemRelative : print.filmSystem, extent,
            (relative ? [scene, negative.image, glow] : [scene, glow]) + film + ends
                + halation(a.halation))
    }

    /// Renders the negative into a half-float buffer once, so edits never re-run the develop (a RAW develop already is
    /// one, MOV-147); its clipped highlights read that buffer lazily. Edits of the result share its halation glow
    /// (`HalationGlowCache`).
    public func materialize(_ negative: Negative) throws -> Negative {
        let buffered = negative.image.pixelBuffer.map { CVPixelBufferGetPixelFormatType($0) == kCVPixelFormatType_64RGBAHalf } ?? false
        if buffered, negative.clippedHighlights != nil { return negative }
        let image = buffered ? negative.image : try materialized(negative.image)
        let highlights = try negative.clipLevel.flatMap { $0 > 0 ? try kernels.clippedHighlights(of: image, clipLevel: $0) : nil }
        return negative.with(image: image, clippedHighlights: highlights, glowCache: HalationGlowCache())
    }

    /// `developed` fitted within `longestEdge` and materialized, with `clippedLight` attached if given (ENGINE.md).
    public func preview(
        _ developed: Negative, longestEdge: CGFloat, clippedLight: ClippedLight? = nil, atItsWhiteBalance: Bool = true
    ) throws -> Negative {
        let preview = try materialize(resized(developed, longestEdge: longestEdge))
        return try clippedLight.map { try attaching($0, to: preview, atItsWhiteBalance: atItsWhiteBalance) } ?? preview
    }

    /// A preview with `clippedLight` and its surround resized to it, without rendering the image again. For light measured
    /// at another white balance the surround is the preview's own: a held one can turn the estimate on or off (MOV-190).
    public func attaching(_ clippedLight: ClippedLight, to preview: Negative, atItsWhiteBalance: Bool = true) throws -> Negative {
        guard let clipLevel = preview.clipLevel, clipLevel > 0 else { return preview }
        var highlights = try clippedLight.highlights(for: preview.image.extent) { extent in
            ClippedHighlights(
                light: try materialized(try kernels.fitted(clippedLight.image, to: extent)),
                surround: clippedLight.surround.stretched(to: extent), fullSizeLight: clippedLight.image)
        }
        if !atItsWhiteBalance {
            highlights.surround = try kernels.surround(
                of: highlights.light, scene: preview.image, clipLevel: clipLevel, keep: materialized)
        }
        return preview.with(image: preview.image, clippedHighlights: highlights, glowCache: HalationGlowCache())
    }

    /// The clipped light, kept at most `ClippedLight.longEdge` long, and surround of a full-size develop; nil without a clip level.
    public func measureClippedLight(of full: Negative) throws -> ClippedLight? {
        guard let clipLevel = full.clipLevel, clipLevel > 0 else { return nil }
        let light = try kernels.clippedLight(of: full.image, clipLevel: clipLevel)
        let scale = min(1, ClippedLight.longEdge / max(full.size.width, full.size.height))
        let kept = full.image.extent.applying(CGAffineTransform(scaleX: scale, y: scale)).integral
        return ClippedLight(
            image: try materialized(try kernels.fitted(light, to: kept)),
            surround: try kernels.surround(of: light, scene: full.image, clipLevel: clipLevel, keep: materialized))
    }

    /// `negative` fitted within `longestEdge` (Lanczos), without clipped highlights at the new size.
    public func resized(_ negative: Negative, longestEdge: CGFloat) -> Negative {
        negative.resized(longestEdge: longestEdge)
    }

    /// `image` rendered into a half-float buffer of its size, at its own origin.
    func materialized(_ image: CIImage) throws -> CIImage {
        let rendered = try context.renderedToBuffer(image, colorSpace: Self.workingSpace)
        // Back at the image's own origin: the surround's reduced blur starts one pixel outside its extent.
        guard image.extent.origin != .zero else { return rendered }
        return rendered.transformed(by: CGAffineTransform(translationX: image.extent.minX, y: image.extent.minY))
    }

    public func cgImage(_ image: CIImage) throws -> CGImage {
        defer { context.clearCaches() }
        guard let cg = context.createCGImage(image, from: image.extent, format: .RGBA8, colorSpace: Self.outputSpace) else {
            throw EmulsionError.renderFailed
        }
        return cg
    }

    /// A viewfinder frame (`Developer.viewfinderNegative(from:)`) with the look. Throws for any other
    /// negative: only a camera frame's preview estimate is known to hold no RAW decode.
    public func viewfinderImage(_ negative: Negative, _ adjustments: Adjustments) throws -> CGImage {
        guard negative.contract == .previewEstimate else { throw EmulsionError.renderFailed }
        let image = try render(negative, adjustments)
        guard let cg = viewfinderContext.createCGImage(image, from: image.extent, format: .RGBA8, colorSpace: Self.outputSpace)
        else { throw EmulsionError.renderFailed }
        return cg
    }

    public enum ExportFormat: String, CaseIterable, Codable, Sendable { case jpeg, heic }

    /// Exif's "uncalibrated" color space, which an iPhone 15 Pro Max writes for its Display P3 photos. Core Image tags
    /// every JPEG as 1, sRGB, unless told otherwise (MOV-129); it leaves the tag out of a HEIC.
    private static let uncalibratedExifColorSpace = 65535

    /// Display P3 file with the look baked in. It carries only `metadata`, never the image's own properties
    /// (MOV-126), and `comment`, the lab build's settings (MOV-179), as the Exif user comment.
    public func export(
        _ image: CIImage, format: ExportFormat, quality: Double = 0.95, comment: String? = nil, metadata: ExportMetadata = .empty
    ) throws -> Data {
        let properties = metadata.adding(comment: comment, exifColorSpace: format == .jpeg ? Self.uncalibratedExifColorSpace : nil)
        switch format {
        case .jpeg: return try jpegData(image, colorSpace: Self.outputSpace, quality: quality, properties: properties)
        case .heic:
            defer { context.clearCaches() }
            guard
                let data = try? context.heif10Representation(
                    of: image.settingProperties(properties), colorSpace: Self.outputSpace,
                    options: Self.options(quality: quality))
            else { throw EmulsionError.renderFailed }
            return data
        }
    }

    /// A JPEG of `image` in `colorSpace`, with the image's properties replaced by `properties`: Core Image writes
    /// them into the file, and they survive the render, so the source's metadata (GPS included) would otherwise be
    /// carried over (MOV-126).
    /// Through the caching context, like every render that may hold a full-size RAW decode (MOV-147).
    func jpegData(_ image: CIImage, colorSpace: CGColorSpace, quality: Double, properties: [String: Any] = [:]) throws -> Data {
        defer { context.clearCaches() }
        guard
            let data = context.jpegRepresentation(
                of: image.settingProperties(properties), colorSpace: colorSpace,
                options: Self.options(quality: quality))
        else { throw EmulsionError.renderFailed }
        return data
    }

    private static func options(quality: Double) -> [CIImageRepresentationOption: Any] {
        [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): quality]
    }
}
