import CoreImage
import CoreVideo
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A developed photo in linear working-space light, ready for the look. `contract` says what
/// that light is: scene light, nominal scene light, or (for display-referred sources) a scene
/// estimate that the renderer prints relative to the photo, so zero edits reproduce it up to
/// the output gamut fit (which compresses chroma above 85% of the P3 boundary).
public struct Negative: @unchecked Sendable {
    public let image: CIImage
    public let contract: InputContract
    /// Stops added at develop so the tones the RAW file's DNG profile renders at mid-gray sit at
    /// scene 0.18: one exact multiply by 2^stops (undo it with −stops). Chosen from the file's own
    /// pixels, so it follows the scene (two shots from one camera can differ); an estimate, not a
    /// metered level. 0 when Apple can't apply a gain table for the file, or it isn't RAW.
    public let exposureAnchorStops: Double
    /// The white balance the RAW file reports (DNG AsShotNeutral), whatever it was developed at;
    /// nil when the photo isn't RAW, so white balance doesn't apply to it.
    public let asShotWhiteBalance: CameraWhiteBalance?
    /// The scene-linear value (working space, brightest channel) at which the input clipped, or nil when it has no
    /// known clip (camera log and video): RAW, the decoder's white 2^(BaselineExposure + anchor); display-referred,
    /// the scene estimate of display white. Light at or above it lost its true radiance; the halation estimate of
    /// clipped energy (`Adjustments.highlightEnergyStops`) starts below it.
    let clipLevel: Double?
    /// The clipped-highlight estimate's inputs for a materialized preview; nil means read them from `image`.
    let clippedHighlights: ClippedHighlights?
    /// The measured energy of the clipped highlights (MOV-158), which halation reads instead of the estimate; at any size.
    let highlightEnergy: HighlightEnergyMap?
    /// Carries the map's light, measured as shot, to this develop's white balance; nil is the identity.
    let whiteBalanceTransform: WhiteBalanceTransform?
    /// The rendered halation glow of a materialized preview (MOV-187); nil never keeps one (exports, viewfinder frames).
    let glowCache: HalationGlowCache?
    /// The photo's long edge at full size when this is a smaller develop of it, so its grain matches the export's
    /// (MOV-230); nil at full size.
    var photoLongEdge: CGFloat?
    public var size: CGSize { image.extent.size }

    init(
        image: CIImage, contract: InputContract, exposureAnchorStops: Double = 0, asShotWhiteBalance: CameraWhiteBalance? = nil,
        clipLevel: Double? = nil, clippedHighlights: ClippedHighlights? = nil, highlightEnergy: HighlightEnergyMap? = nil,
        whiteBalanceTransform: WhiteBalanceTransform? = nil, glowCache: HalationGlowCache? = nil,
        photoLongEdge: CGFloat? = nil
    ) {
        self.image = image
        self.contract = contract
        self.exposureAnchorStops = exposureAnchorStops
        self.asShotWhiteBalance = asShotWhiteBalance
        self.clipLevel = clipLevel
        self.clippedHighlights = clippedHighlights
        self.highlightEnergy = highlightEnergy
        self.whiteBalanceTransform = whiteBalanceTransform
        self.glowCache = glowCache
        self.photoLongEdge = photoLongEdge
    }

    /// This negative with another image of the same light (resized or rendered into a buffer), and its clipped
    /// highlights at that image's size. It keeps no glow without a new `glowCache`: a kept one belongs to one image.
    func with(image: CIImage, clippedHighlights: ClippedHighlights?, glowCache: HalationGlowCache? = nil) -> Negative {
        Negative(
            image: image, contract: contract, exposureAnchorStops: exposureAnchorStops, asShotWhiteBalance: asShotWhiteBalance,
            clipLevel: clipLevel, clippedHighlights: clippedHighlights, highlightEnergy: highlightEnergy,
            whiteBalanceTransform: whiteBalanceTransform, glowCache: glowCache, photoLongEdge: photoLongEdge)
    }

    /// Scaled down (Lanczos) to `longestEdge` on its long side; unchanged when it already fits.
    func resized(longestEdge: CGFloat) -> Negative {
        let scale = min(1, longestEdge / max(size.width, size.height))
        guard scale < 1 else { return self }
        let fitted = CGRect(x: 0, y: 0, width: floor(size.width * scale), height: floor(size.height * scale))
        var smaller = with(image: image.lanczosScaled(by: scale).cropped(to: fitted), clippedHighlights: nil)
        smaller.photoLongEdge = photoLongEdge ?? max(size.width, size.height)
        return smaller
    }
}

/// Turns camera data into linear light for the film system. RAW (ProRAW or Bayer DNG) goes
/// through Apple's CIRAWFilter with its rendering bypassed, so highlights keep their headroom
/// above 1.0. Display-referred photos only get an estimate of scene light from the neutral
/// film curve: the camera's rendering can't be undone.
public struct Developer {
    let kernels: Kernels
    /// The renderer's caching context (MOV-147), for preview-size RAW develops; a full-size one makes its own.
    private let context: CIContext

    init(kernels: Kernels, context: CIContext) {
        self.kernels = kernels
        self.context = context
    }

    public static func isRAW(_ data: Data) -> Bool { rawTypeIdentifier(of: data) != nil }

    /// Whether `data` is a camera RAW file, other than a DNG, that Apple's decoder can't read: at most its small camera-made
    /// preview opens, so imports refuse it. `develop` still opens that preview, so photos imported before this check keep
    /// working.
    public static func isUnreadableCameraRAW(_ data: Data) -> Bool {
        guard let type = rawTypeIdentifier(of: data) else { return TIFFSensorData.isPresent(in: data) }
        return type != dngTypeIdentifier && !decoderReads(data, as: type)
    }

    private static func decoderReads(_ data: Data, as type: String) -> Bool {
        CIRAWFilter(imageData: data, identifierHint: type).map { $0.nativeSize != .zero } ?? false
    }

    static let dngTypeIdentifier = "com.adobe.raw-image"

    /// The RAW type of `data`, or nil when it isn't RAW. Read from memory, ImageIO types many
    /// DNGs as plain TIFF (23 of 25 ProRAW files tested, MOV-79) and CIRAWFilter then decodes
    /// them as TIFF too (BaselineExposure ignored, values capped at 1.0), so a file that isn't
    /// RAW on its own is asked again with a DNG hint. The hint also turns ordinary TIFFs into RAW,
    /// so without a DNG version the decoder has the last word: it reports a TIFF as empty
    /// (measured, macOS 27.2). A DNG it can't decode stays RAW, so it fails instead of opening as its preview.
    private static func rawTypeIdentifier(of data: Data) -> String? {
        func rawType(of source: CGImageSource?) -> String? {
            guard let type = source.flatMap(CGImageSourceGetType) as String?, UTType(type)?.conforms(to: .rawImage) == true
            else { return nil }
            return type
        }
        if let type = rawType(of: CGImageSourceCreateWithData(data as CFData, nil)) { return type }
        let hint = [kCGImageSourceTypeIdentifierHint: dngTypeIdentifier] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, hint), let type = rawType(of: source) else { return nil }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let dng = properties?[kCGImagePropertyDNGDictionary] as? [CFString: Any]
        if dng?[kCGImagePropertyDNGVersion] != nil { return type }
        return decoderReads(data, as: type) ? type : nil
    }

    /// `maxDimension` develops a smaller image for fast previews. RAW files whose DNG profile
    /// brightens through a gain table get the same `exposureAnchorStops` at any size and any
    /// white balance. `whiteBalance` (clamped to Apple's ranges) replaces the file's as-shot white
    /// balance; nil keeps it, and photos that aren't RAW ignore it. nil `exposureAnchorStops`
    /// measures the anchor (as shot); a caller that already developed this file passes the anchor
    /// that develop reported, which skips the measurement. Non-RAW data ignores it.
    public func develop(
        _ data: Data, maxDimension: CGFloat? = nil, whiteBalance: CameraWhiteBalance? = nil, exposureAnchorStops: Double? = nil
    ) throws -> Negative {
        try develop(data, maxDimension: maxDimension, whiteBalance: whiteBalance, anchor: Self.anchorChoice(exposureAnchorStops))
    }

    func develop(
        _ data: Data, maxDimension: CGFloat?, whiteBalance: CameraWhiteBalance? = nil, anchor: ExposureAnchor.Choice
    ) throws -> Negative {
        // The pool frees a full-size decode's context here, not after the caller has rendered the look (MOV-228).
        let raw = try autoreleasepool {
            try rawDecoder(data, maxDimension: maxDimension, anchor: anchor)?.negative(whiteBalance: whiteBalance)
        }
        if let raw { return raw }
        // Known limitation: HDR stills are read as their SDR rendition (a gain map is ignored,
        // PQ/HLG stills are tone-mapped by Core Image), so HDR headroom is discarded until MOV-49.
        guard var image = CIImage(data: data, options: Self.displayReferredDecodeOptions), !image.extent.isEmpty,
            !image.extent.isInfinite
        else { throw EmulsionError.unsupportedPhoto }
        let longEdge = max(image.extent.width, image.extent.height)
        guard let maxDimension, maxDimension < longEdge else { return try sceneFromDisplay(Self.normalized(image)) }
        image = image.lanczosScaled(by: maxDimension / longEdge)
        var preview = try sceneFromDisplay(Self.normalized(image))
        preview.photoLongEdge = longEdge
        return preview
    }

    /// How display-referred stills decode: EXIF orientation applied, HDR stills as their SDR rendition.
    static var displayReferredDecodeOptions: [CIImageOption: Any] { [.applyOrientationProperty: true, .toneMapHDRtoSDR: true] }

    /// The decoder of a RAW file, kept by the caller to develop it again at other white balances
    /// without decoding it again; nil when `data` isn't RAW. `develop` is one `negative` of a
    /// decoder, so both give the same pixels (a preview that measures its anchor: within the
    /// draft tolerance). `maxDimension` and `exposureAnchorStops` as in `develop`. Throws when measuring the anchor fails.
    public func rawDecoder(_ data: Data, maxDimension: CGFloat? = nil, exposureAnchorStops: Double? = nil) throws -> RAWDecoder? {
        if exposureAnchorStops != nil || maxDimension == nil {
            return try rawDecoder(data, maxDimension: maxDimension, anchor: Self.anchorChoice(exposureAnchorStops))
        }
        // A preview decoder that measured its anchor stays out of draft mode (switching it on
        // decodes the file again) and renders every develop from the full-size decode: 3 to 4
        // times slower per white balance step on 12 MP (Mac, MOV-137). So one decoder measures
        // and a second, in draft mode, is kept.
        guard let measured = try rawDecoder(data, maxDimension: ExposureAnchor.thumbnailLongEdge, anchor: .measured) else { return nil }
        return try rawDecoder(data, maxDimension: maxDimension, anchor: .known(stops: measured.exposureAnchorStops))
    }

    func rawDecoder(_ data: Data, maxDimension: CGFloat?, anchor: ExposureAnchor.Choice) throws -> RAWDecoder? {
        guard let raw = Self.rawFilter(data) else { return nil }
        // Core Image keeps part of a full-size decode allocated for as long as its context lives (MOV-165).
        let context = maxDimension == nil ? CIContext(options: Renderer.fullSizeDecodeContextOptions) : context
        Self.bypassAppleRendering(raw)
        var anchorStops = 0.0
        var measuresAnchor = false
        switch anchor {
        // isLocalToneMapSupported: Apple can apply a gain table (ProfileGainTableMap) for this
        // file. Deliberately excluded, anchor 0: a DNG with a tone curve but no gain table, and
        // non-DNG RAW, where Apple's boost is its own look curve rather than the file's profile.
        case .measured where raw.isLocalToneMapSupported:
            Self.applyPreviewScale(raw, maxDimension: ExposureAnchor.thumbnailLongEdge, allowsDraftMode: false)
            anchorStops = try ExposureAnchor.stops(of: raw, context: context)
            measuresAnchor = true
        case .known(let stops):
            anchorStops = stops
        case .measured, .none:
            break
        }
        // Draft mode stays off after the anchor's thumbnails: switching it on decodes the file again.
        Self.applyPreviewScale(raw, maxDimension: maxDimension, allowsDraftMode: !measuresAnchor)
        // The anchor was measured as shot; the decoder sets each develop's white balance after it.
        return RAWDecoder(raw, exposureAnchorStops: anchorStops, longestEdge: maxDimension, context: context)
    }

    /// The white balance a RAW file reports, read without developing it; nil when `data` isn't RAW.
    public static func asShotWhiteBalance(of data: Data) -> CameraWhiteBalance? {
        rawFilter(data).map(RAWDecoder.whiteBalance(of:))
    }

    private static func anchorChoice(_ exposureAnchorStops: Double?) -> ExposureAnchor.Choice {
        exposureAnchorStops.map { .known(stops: $0) } ?? .measured
    }

    /// Apple's RAW decoder for `data`, or nil when it isn't RAW.
    private static func rawFilter(_ data: Data) -> CIRAWFilter? {
        rawTypeIdentifier(of: data).flatMap { CIRAWFilter(imageData: data, identifierHint: $0) }
    }

    /// Decodes at most `maxDimension` on the long edge (nil: full size), in RAW draft mode when
    /// that's smaller and `allowsDraftMode`.
    static func applyPreviewScale(_ raw: CIRAWFilter, maxDimension: CGFloat?, allowsDraftMode: Bool) {
        let native = raw.nativeSize
        let scale = maxDimension.map { min(1, $0 / max(native.width, native.height)) } ?? 1
        raw.scaleFactor = Float(scale)
        raw.isDraftModeEnabled = allowsDraftMode && scale < 1
    }

    /// A thousandth of Apple's default 0.1. At exactly 0 Apple's decode intermittently fills whole render tiles with
    /// another intermediate (MOV-147, docs/ENGINE.md "RAW decode corruption").
    static let nearZeroContrast: Float = 1e-4

    /// Bypass Apple's rendering: no tone boost, local tone mapping, extra contrast, gamut
    /// mapping or shadow bias. What remains is demosaiced, white-balanced, linear scene light
    /// scaled by the file's BaselineExposure (the exposure anchor comes after); noise reduction,
    /// sharpening, lens correction and the decoder version stay at the file's defaults (the
    /// opt-in RAW decoder 9 is deliberately not used: docs/ENGINE.md, MOV-10). Measured on
    /// synthetic DNGs and 25 real files (MOV-79, `RAWDevelopTests`).
    static func bypassAppleRendering(_ raw: CIRAWFilter) {
        raw.boostAmount = 0
        // 1 is neutral (below 1 darkens the shadows; the file default is 0.9). It has no effect
        // while boost is 0 (pixel-identical develop, MOV-134) and only matters for the exposure
        // anchor's profile render. Set once, so the anchor's two thumbnails share one decode.
        raw.boostShadowAmount = 1
        if raw.isLocalToneMapSupported { raw.localToneMapAmount = 0 }
        if raw.isContrastSupported { raw.contrastAmount = nearZeroContrast }
        // EDR 1–2 re-expands ProRAW highlights non-linearly and shifts midtones; 0 keeps them linear.
        raw.extendedDynamicRangeAmount = 0
        // Apple's gamut mapping clips highlights near 1.0 and pulls saturated colours inward;
        // without it out-of-gamut colours stay negative for the film model to handle.
        raw.isGamutMappingEnabled = false
        // A rendering default of 5 on cameras Apple has no profile for (bends the shadows); 0 on iPhone ProRAW.
        raw.shadowBias = 0
        // Clipped channels are estimated from unclipped ones so blown highlights stay neutral:
        // an estimate, not measured light.
        if raw.isHighlightRecoverySupported { raw.isHighlightRecoveryEnabled = true }
    }

    /// Display-referred linear image → a scene estimate: per channel, the neutral exposure whose
    /// print matches the display value, with white and black held at a finite ceiling and floor
    /// (`FilmModel.sceneEstimate(fromDisplay:)`). Not a recovery of the scene.
    public func sceneFromDisplay(_ image: CIImage) throws -> Negative {
        let args: [Any] = [image] + FilmLook.stock.displayToSceneArguments()
        return Negative(
            image: try kernels.run(kernels.printing(on: FilmLook.stock).displayToScene, image.extent, args), contract: .displayReferred,
            clipLevel: FilmLook.displayWhiteScene)
    }

    /// Decode R′G′B′ code values (an image created without color matching, sample = code / 1023)
    /// coded in `range`, from a camera or display encoding into light under `space.contract`. The codes are premultiplied
    /// by alpha, so a frame with an unused fourth byte needs a format without alpha.
    public func scene(fromEncoded image: CIImage, as space: InputColorSpace, range: SignalRange) throws -> Negative {
        try scene(fromWorkingLight: workingLight(fromEncoded: image, as: space, range: range), as: space)
    }

    /// Decode a 10-bit Y′CbCr video frame (`x420`, `xf20`, `x422` or `xf22`) into light under
    /// `space.contract`.
    /// `signal` defaults to the frame's own range and matrix tag; pass it to override a mistagged file.
    /// The frame stays retained and locked while the returned negative's image is alive, so a
    /// frame source should `materialize` (or drop) it before holding it across frames.
    public func scene(fromYCbCr frame: CVPixelBuffer, as space: InputColorSpace, signal: VideoSignal? = nil) throws -> Negative {
        guard let layout = YCbCrLayout(frame), let (luma, chroma) = layout.planes(of: frame) else {
            throw EmulsionError.unsupportedVideoFormat
        }
        let signal = signal ?? VideoSignal(frame: frame, layout: layout, fallbackMatrix: space.defaultYCbCrMatrix)
        let transform = CurveInputTransform(ycbcrIn: signal, sampleUnitsPerCode: YCbCrLayout.sampleUnitsPerCode, for: space)
        let light = try workingLight(kernels.ycbcrInputTransform, luma.extent, [luma, chroma], transform, as: space)
        return try scene(fromWorkingLight: light, as: space)
    }

    /// The input transform alone (curve and gamut matrix): working-space light before display
    /// encodings get their scene estimate.
    func workingLight(fromEncoded image: CIImage, as space: InputColorSpace, range: SignalRange) throws -> CIImage {
        let transform = CurveInputTransform(rgbIn: range, sampleUnitsPerCode: 1 / 1023, for: space)
        return try workingLight(kernels.inputTransform, image.extent, [image], transform, as: space)
    }

    private func workingLight(
        _ kernel: CIColorKernel, _ extent: CGRect, _ images: [CIImage], _ transform: CurveInputTransform, as space: InputColorSpace
    ) throws -> CIImage {
        try kernels.run(kernel, extent, images + transform.rows + [Double(space.curve)] + CIVector.rows(of: space.toWorking))
    }

    private func scene(fromWorkingLight light: CIImage, as space: InputColorSpace) throws -> Negative {
        space.contract == .displayReferred ? try sceneFromDisplay(light) : Negative(image: light, contract: space.contract)
    }

    /// Crops to whole pixels and moves the origin to (0, 0).
    static func normalized(_ image: CIImage) -> CIImage {
        let e = image.extent.integral
        return image.cropped(to: e).transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
    }
}
