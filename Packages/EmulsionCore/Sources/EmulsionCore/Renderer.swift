import CoreImage
import CoreVideo
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Renders a Negative with the Emulsion look and the user's adjustments. One instance per
/// render actor; previews and exports run the same graph, with spatial effects sized
/// relative to the image so they agree across resolutions.
///
/// `@unchecked Sendable`: every stored property is a `let`. `CIContext` is thread-safe (Apple:
/// CIContext.h), and the loaded `CIColorKernel`s are only read.
public final class Renderer: @unchecked Sendable {
    public static let outputSpace = CGColorSpace(name: CGColorSpace.displayP3)!
    /// Core Image working space: extended linear sRGB, half float.
    static let workingSpace = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
    let kernels: Kernels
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
        kernels = try Kernels()
        context = CIContext(options: Self.contextOptions)
        viewfinderContext = CIContext(options: Self.contextOptions.merging([.cacheIntermediates: false]) { $1 })
        developer = Developer(kernels: kernels, context: context)
    }

    /// Scene light → display light (in the working space), look applied. Display-referred
    /// negatives are printed relative to the photo they were developed from.
    public func render(_ negative: Negative, _ adjustments: Adjustments) throws -> CIImage {
        let a = adjustments.clamped()
        let extent = negative.image.extent
        // Halation and grain act inside the film kernels, on layer exposure and negative density
        // (see `Halation`, `Grain`); with both off the film kernels run without them.
        let glow =
            a.halation > 0
            ? try kernels.halationGlow(
                of: exposedScene(negative, a), model: a.model, saturation: a.printSaturation,
                energy: Halation.highlightEnergy(stops: a.highlightEnergyStops, clipLevel: negative.clipLevel),
                clippedLight: negative.clippedLight) : nil
        let noise = a.grain > 0 ? try kernels.grainNoise(extent, seed: a.seed) : nil
        var image = try filmPrint(negative, glow: glow, noise: noise, a)
        if a.scanToning > 0 {
            image = try kernels.scanToned(image, amount: a.scanToning)
        }
        if a.highlights != 0 || a.shadows != 0 {
            image = try kernels.applyLocalTone(image, shadows: a.shadows, highlights: a.highlights)
        }
        return image.cropped(to: extent)
    }

    /// The scene light the negative is exposed to: what the halation source and the film kernels both read, so
    /// anything that adds exposure here (a light leak, MOV-150) gets halation and grain with it. Today the developed
    /// light itself; the exposure control and the rating act inside the kernels (`filmPrint`). For display-referred
    /// negatives the film kernels also read this as the photo's own estimate (`filmSystemRelative`), so added light
    /// must keep that reading in mind.
    func exposedScene(_ negative: Negative, _ a: Adjustments) -> CIImage {
        negative.image
    }

    /// The film kernels: `negative` printed under clamped adjustments `a` with their stock, with the halation `glow`
    /// (`Kernels.halationGlow`) and grain `noise` (`Kernels.grainNoise`) over its extent; a missing
    /// one adds exactly nothing (a black sampler, and k = 0 or σ·0). With neither, the variants
    /// without samplers and texture arguments (`filmSystemPlain`, `filmSystemRelativePlain`) run.
    /// The rating (`Adjustments.ratingStops`) is folded into the exposure and printer-light arguments.
    func filmPrint(_ negative: Negative, glow: CIImage?, noise: CIImage?, _ a: Adjustments) throws -> CIImage {
        let scene = exposedScene(negative, a)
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
            + Grain.kernelArguments(amount: a.grain, longEdge: max(extent.width, extent.height))
        return try kernels.run(
            relative ? kernels.filmSystemRelative : kernels.filmSystem, extent,
            [scene, glow ?? black, noise ?? black] + film + ends + texture)
    }

    /// Develop once: render the (lazy) negative into a half-float buffer so interactive edits
    /// only re-run the look, never the RAW demosaic. Extended-range values are preserved. Its clipped light stays lazy
    /// (most edits never read it); `attachingClippedLight` materializes one.
    public func materialize(_ negative: Negative) throws -> Negative {
        try negative.with(image: materialized(negative.image), clippedLight: negative.clippedLight)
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
        return CIImage(cvPixelBuffer: buffer, options: [.colorSpace: Self.workingSpace])
    }

    /// `negative` fitted within `longestEdge` (Lanczos). With a clip level, its clipped light, taken at `negative`'s
    /// size, is resized the same way, so the clipped-highlight estimate doesn't depend on the size (area resampling
    /// keeps the clipped light's energy where the resized image no longer reaches the clip).
    public func resized(_ negative: Negative, longestEdge: CGFloat) throws -> Negative {
        let scale = min(1, longestEdge / max(negative.size.width, negative.size.height))
        guard scale < 1 else { return negative }
        let e = CGRect(x: 0, y: 0, width: floor(negative.size.width * scale), height: floor(negative.size.height * scale))
        return negative.with(
            image: negative.image.lanczosScaled(by: scale).cropped(to: e),
            clippedLight: try clippedLight(of: negative).map { $0.lanczosScaled(by: scale).cropped(to: e) })
    }

    /// `preview`, a smaller develop of the same photo, white balance and anchor as `full` (a RAW draft decode, which
    /// averages small lamps away before any clip test), with `full`'s clipped light resized to it and materialized.
    /// The clipped-highlight estimate then matches the full-size render's. Unchanged without a clip level.
    public func attachingClippedLight(of full: Negative, to preview: Negative) throws -> Negative {
        guard let clipped = try clippedLight(of: full) else { return preview }
        let scale = max(preview.size.width, preview.size.height) / max(full.size.width, full.size.height)
        let fitted = (scale < 1 ? clipped.lanczosScaled(by: scale) : clipped).cropped(to: preview.image.extent)
        return preview.with(image: preview.image, clippedLight: try materialized(fitted))
    }

    /// `preview` with the clipped light `previous` carries (`attachingClippedLight`), for a develop of the same photo
    /// at the same size and another white balance: what an interactive white balance drag shows until it settles,
    /// since white balance changes the clipped light only slightly. Nil when `previous` carries none or differs in size.
    public func reusingClippedLight(of previous: Negative, for preview: Negative) -> Negative? {
        guard let clipped = previous.clippedLight, previous.size == preview.size, preview.clipLevel != nil else { return nil }
        return preview.with(image: preview.image, clippedLight: clipped)
    }

    /// The clipped light at `negative`'s size: its own, or taken from its image; nil without a clip level.
    private func clippedLight(of negative: Negative) throws -> CIImage? {
        guard let clipLevel = negative.clipLevel, clipLevel > 0 else { return nil }
        return try negative.clippedLight ?? kernels.clippedLight(of: negative.image, energy: Halation.clippedRange(clipLevel: clipLevel))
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
        let options = [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): quality]
        // Core Image writes an image's properties into the file, and they survive the film
        // render, so the source's metadata (GPS included) is cleared first (MOV-126).
        let image = image.settingProperties([:])
        let data: Data?
        defer { context.clearCaches() }
        switch format {
        case .jpeg: data = context.jpegRepresentation(of: image, colorSpace: Self.outputSpace, options: options)
        case .heic: data = try? context.heif10Representation(of: image, colorSpace: Self.outputSpace, options: options)
        }
        guard let data else { throw EmulsionError.renderFailed }
        return data
    }
}
