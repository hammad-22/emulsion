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
    /// For every render but viewfinder frames, and the developer's: any of these graphs may hold a
    /// RAW decode, and a full-size one comes back with corrupted tiles from a context that doesn't
    /// cache intermediates (MOV-147, docs/ENGINE.md). Each render clears the caches after itself.
    private let context: CIContext
    /// Viewfinder frames only (`viewfinderImage`), which hold no RAW decode, so they skip the
    /// caching context's per-frame cache write and clear (+0.8 ms per 1600 px frame, Mac).
    private let viewfinderContext: CIContext
    static var contextOptions: [CIContextOption: Any] {
        [
            .workingColorSpace: workingSpace, .workingFormat: CIFormat.RGBAh, .outputColorSpace: outputSpace,
            .cacheIntermediates: true,
        ]
    }

    public init() throws {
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
    /// process renders previews and exports alike.
    public func render(_ negative: Negative, _ adjustments: Adjustments, intent: RenderIntent = .preview) throws -> CIImage {
        let a = adjustments.clamped()
        switch a.process {
        case .film: return try renderFilm(negative, a)
        case .digicam: return try renderDigicam(negative, a, intent: intent)
        }
    }

    private func renderFilm(_ negative: Negative, _ a: Adjustments) throws -> CIImage {
        let extent = negative.image.extent
        let scene = try exposedScene(negative, a)
        // The estimate reads a preview's attached clipped highlights, else the developed light's (never the leak's).
        var estimate: (energy: SIMD4<Double>, highlights: ClippedHighlights)?
        if a.usesClippedHighlightEstimate, let clipLevel = negative.clipLevel,
            let energy = Halation.highlightEnergy(stops: a.highlightEnergyStops, clipLevel: clipLevel)
        {
            let highlights = try negative.clippedHighlights ?? kernels.clippedHighlights(of: negative.image, clipLevel: clipLevel)
            estimate = (energy, highlights)
        }
        // Halation and grain act inside the film kernels, on layer exposure and negative density
        // (see `Halation`, `Grain`); with both off the film kernels run without them.
        let glow =
            a.halation > 0 ? try kernels.halationGlow(of: scene, model: a.model, saturation: a.printSaturation, estimate: estimate) : nil
        let noise = a.grain > 0 ? try kernels.grainNoise(extent, seed: a.seed, size: a.grainSize) : nil
        var image = try filmPrint(negative, exposed: scene, glow: glow, noise: noise, a)
        if a.scanToning > 0 {
            image = try kernels.scanToned(image, amount: a.scanToning)
        }
        if a.highlights != 0 || a.shadows != 0 {
            image = try kernels.applyLocalTone(image, shadows: a.shadows, highlights: a.highlights)
        }
        return image.cropped(to: extent)
    }

    /// The scene light the negative is exposed to: the developed light plus a light leak, if any (docs/ENGINE.md,
    /// "Exposed scene").
    func exposedScene(_ negative: Negative, _ a: Adjustments) throws -> CIImage {
        guard a.lightLeak > 0 else { return negative.image }
        return try kernels.lightLeaked(negative.image, model: a.model, amount: a.lightLeak, variation: a.lightLeakVariation)
    }

    /// The film kernels: `negative` printed under clamped adjustments `a` with their stock, with the halation `glow`
    /// (`Kernels.halationGlow`) and grain `noise` (`Kernels.grainNoise`) over its extent; a missing
    /// one adds exactly nothing (a black sampler, and k = 0 or σ·0). With neither, the variants
    /// without samplers and texture arguments (`filmSystemPlain`, `filmSystemRelativePlain`) run.
    /// The rating (`Adjustments.ratingStops`) is folded into the exposure and printer-light arguments. `exposed` is
    /// `exposedScene(negative, a)` when the caller has it already.
    func filmPrint(_ negative: Negative, exposed: CIImage? = nil, glow: CIImage?, noise: CIImage?, _ a: Adjustments) throws -> CIImage {
        let scene = try exposed ?? exposedScene(negative, a)
        let extent = scene.extent
        let model = a.model
        let film = model.kernelArguments(
            lights: a.printerLights + model.ratingPrinterLights(stops: a.ratingStops), exposure: a.exposure + a.ratingStops,
            saturation: a.printSaturation)
        // A finished picture is printed relative to itself: zero edits reproduce it up to the
        // output gamut fit (chroma above 85% of the P3 boundary is compressed). Its scene estimate is made with the
        // standard stock (`Developer.sceneFromDisplay`), so another stock reproduces it only approximately.
        let relative = negative.contract == .displayReferred
        let ends = relative ? model.relativeArguments : []
        guard glow != nil || noise != nil else {
            return try kernels.run(
                relative ? kernels.filmSystemRelativePlain : kernels.filmSystemPlain, extent, [scene] + film + ends)
        }
        let black = CIImage(color: .black).cropped(to: extent)
        let texture =
            Halation.kernelArguments(for: model, amount: a.halation, backing: a.backing)
            + Grain.kernelArguments(amount: a.grain, size: a.grainSize, color: a.grainColor, longEdge: max(extent.width, extent.height))
        return try kernels.run(
            relative ? kernels.filmSystemRelative : kernels.filmSystem, extent,
            [scene, glow ?? black, noise ?? black] + film + ends + texture)
    }

    /// Renders the negative into a half-float buffer once, so edits never re-run the develop; its clipped
    /// highlights read that buffer lazily.
    public func materialize(_ negative: Negative) throws -> Negative {
        let image = try materialized(negative.image)
        guard let clipLevel = negative.clipLevel, clipLevel > 0 else { return negative.with(image: image, clippedHighlights: nil) }
        return negative.with(image: image, clippedHighlights: try kernels.clippedHighlights(of: image, clipLevel: clipLevel))
    }

    /// `developed` fitted within `longestEdge` and materialized, with `clippedLight` attached if given (ENGINE.md).
    public func preview(_ developed: Negative, longestEdge: CGFloat, clippedLight: ClippedLight? = nil) throws -> Negative {
        let preview = try materialize(resized(developed, longestEdge: longestEdge))
        return try clippedLight.map { try attaching($0, to: preview) } ?? preview
    }

    /// A preview with `clippedLight` resized to it and its surround, without rendering the image again.
    public func attaching(_ clippedLight: ClippedLight, to preview: Negative) throws -> Negative {
        guard let clipLevel = preview.clipLevel, clipLevel > 0 else { return preview }
        let highlights = try clippedLight.highlights(for: preview.image.extent) { extent in
            try kernels.clippedHighlights(
                of: preview.image, clipLevel: clipLevel, light: fitting(clippedLight.image, to: extent), keep: materialized)
        }
        return preview.with(image: preview.image, clippedHighlights: highlights)
    }

    /// The clipped light of a full-size develop, kept at most `ClippedLight.longEdge` long; nil without a clip level.
    public func measureClippedLight(of full: Negative) throws -> ClippedLight? {
        guard let clipLevel = full.clipLevel, clipLevel > 0 else { return nil }
        let light = try kernels.clippedLight(of: full.image, clipLevel: clipLevel)
        let scale = min(1, ClippedLight.longEdge / max(full.size.width, full.size.height))
        let kept = full.image.extent.applying(CGAffineTransform(scaleX: scale, y: scale)).integral
        return ClippedLight(image: try materialized(fitting(light, to: kept)))
    }

    /// `negative`'s image fitted within `longestEdge` (Lanczos).
    func resized(_ negative: Negative, longestEdge: CGFloat) -> Negative {
        let scale = min(1, longestEdge / max(negative.size.width, negative.size.height))
        guard scale < 1 else { return negative }
        let e = CGRect(x: 0, y: 0, width: floor(negative.size.width * scale), height: floor(negative.size.height * scale))
        return negative.with(image: negative.image.lanczosScaled(by: scale).cropped(to: e), clippedHighlights: nil)
    }

    /// Clipped light resized to fill `extent` by Lanczos, which keeps its energy.
    private func fitting(_ light: CIImage, to extent: CGRect) -> CIImage {
        let scale = max(extent.width, extent.height) / max(light.extent.width, light.extent.height)
        return (scale == 1 ? light : light.lanczosScaled(by: scale)).cropped(to: extent)
    }

    /// `image` rendered into a half-float buffer of its size.
    private func materialized(_ image: CIImage) throws -> CIImage {
        var buffer: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:], kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary
        guard
            CVPixelBufferCreate(nil, Int(image.extent.width), Int(image.extent.height), kCVPixelFormatType_64RGBAHalf, attributes, &buffer)
                == kCVReturnSuccess, let buffer
        else { throw EmulsionError.renderFailed }
        defer { context.clearCaches() }
        context.render(image, to: buffer, bounds: image.extent, colorSpace: Self.workingSpace)
        let rendered = CIImage(cvPixelBuffer: buffer, options: [.colorSpace: Self.workingSpace])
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

    /// Display P3 file with the look baked in; source metadata (GPS etc.) is not carried over.
    public func export(_ image: CIImage, format: ExportFormat, quality: Double = 0.95) throws -> Data {
        switch format {
        case .jpeg: return try jpegData(image, colorSpace: Self.outputSpace, quality: quality)
        case .heic:
            defer { context.clearCaches() }
            guard
                let data = try? context.heif10Representation(
                    of: image.settingProperties([:]), colorSpace: Self.outputSpace, options: Self.options(quality: quality))
            else { throw EmulsionError.renderFailed }
            return data
        }
    }

    /// A JPEG of `image` in `colorSpace`, with the image's properties cleared: Core Image writes them
    /// into the file, and they survive the render, so the source's metadata (GPS included) would
    /// otherwise be carried over (MOV-126).
    /// Through the caching context, like every render that may hold a full-size RAW decode (MOV-147).
    func jpegData(_ image: CIImage, colorSpace: CGColorSpace, quality: Double) throws -> Data {
        defer { context.clearCaches() }
        guard
            let data = context.jpegRepresentation(
                of: image.settingProperties([:]), colorSpace: colorSpace, options: Self.options(quality: quality))
        else { throw EmulsionError.renderFailed }
        return data
    }

    private static func options(quality: Double) -> [CIImageRepresentationOption: Any] {
        [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): quality]
    }
}
