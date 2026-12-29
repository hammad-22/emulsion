import CoreImage
import Foundation

/// Apple's RAW decoder kept alive for one file, so developing it again at another white balance
/// neither reads nor decodes the file again (MOV-137): only the white balance and what follows it
/// are rendered. It holds the file's bytes and the decoder's caches, so keep one, for the photo
/// being edited. Not thread-safe: use it from one actor.
public final class RAWDecoder {
    private let raw: CIRAWFilter
    private let context: CIContext
    /// The develop's size limit: a draft decode may come back larger than asked.
    private let longestEdge: CGFloat?
    /// The neutral as the filter reported it before anything set it.
    private let asShot: (temperature: Float, tint: Float)
    /// An untouched filter develops the file's own neutral, which setting it doesn't reproduce
    /// bit for bit, so as shot is only set again after another white balance was.
    private var hasSetNeutral = false
    let asShotWhiteBalance: CameraWhiteBalance
    /// Measured or given once, as shot, when the decoder was made; the same at every white balance.
    public let exposureAnchorStops: Double

    /// `raw` is configured for the develop (rendering bypassed, preview scale set) and still as shot.
    init(_ raw: CIRAWFilter, exposureAnchorStops: Double, longestEdge: CGFloat? = nil, context: CIContext) {
        self.raw = raw
        self.context = context
        self.longestEdge = longestEdge
        self.exposureAnchorStops = exposureAnchorStops
        asShot = (raw.neutralTemperature, raw.neutralTint)
        asShotWhiteBalance = Self.whiteBalance(of: raw)
    }

    /// The file developed at `whiteBalance` (clamped to Apple's ranges; nil is as shot), fitted to `longestEdge` when
    /// that is smaller than the decoder's own size. Apple's decode is rendered here, once, alone, through the caching
    /// context into a half-float buffer, so no look or export render ever reads it (MOV-147, docs/ENGINE.md).
    public func negative(whiteBalance: CameraWhiteBalance? = nil, longestEdge: CGFloat? = nil) throws -> Negative {
        var decoded = try decode(whiteBalance: whiteBalance)
        if let fit = [longestEdge, self.longestEdge].compactMap(\.self).min() { decoded = decoded.resized(longestEdge: fit) }
        return Negative(
            image: try context.renderedToBuffer(decoded.image, colorSpace: Renderer.workingSpace), contract: decoded.contract,
            exposureAnchorStops: exposureAnchorStops, asShotWhiteBalance: asShotWhiteBalance, clipLevel: decoded.clipLevel,
            photoLongEdge: decoded.photoLongEdge)
    }

    /// Apple's lazy decode at `whiteBalance`, for `negative` only; tests read it to measure the decoder in float.
    func decode(whiteBalance: CameraWhiteBalance?) throws -> Negative {
        // Setting the neutral doesn't make the filter decode the file again (measured, MOV-10).
        if let whiteBalance = whiteBalance?.clamped() {
            raw.neutralTemperature = Float(whiteBalance.temperature)
            raw.neutralTint = Float(whiteBalance.tint)
            hasSetNeutral = true
        } else if hasSetNeutral {
            raw.neutralTemperature = asShot.temperature
            raw.neutralTint = asShot.tint
        }
        guard var output = raw.outputImage, !output.extent.isEmpty, !output.extent.isInfinite else {
            throw EmulsionError.unsupportedPhoto
        }
        if exposureAnchorStops != 0 {
            output = output.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: exposureAnchorStops])
        }
        // The decoder's white is 1.0 scaled by the file's BaselineExposure, then the anchor's multiply. Measured
        // with BaselineExposure set to 0 on two iPhone 15 Pro Max night DNGs and an iPhone 12 Pro file: per-channel
        // maxima 0.91–1.09, one channel up to 1.47 where white-balance gains lift clipped light.
        let clipLevel = pow(2, Double(raw.baselineExposure) + exposureAnchorStops)
        return Negative(
            image: Developer.normalized(output), contract: .sceneReferred, exposureAnchorStops: exposureAnchorStops,
            asShotWhiteBalance: asShotWhiteBalance, clipLevel: clipLevel,
            photoLongEdge: raw.scaleFactor < 1 ? max(raw.nativeSize.width, raw.nativeSize.height) : nil)
    }

    /// The temperature and tint the decoder is set to: as shot on a filter nothing has changed.
    static func whiteBalance(of raw: CIRAWFilter) -> CameraWhiteBalance {
        CameraWhiteBalance(temperature: Double(raw.neutralTemperature), tint: Double(raw.neutralTint))
    }
}

extension RAWDecoder {
    /// The file developed at `whiteBalance` (nil: as shot) at `WhiteBalanceSample.longEdge`, read back, for fitting
    /// the white-balance transform of a measured highlight map (MOV-158). One small develop.
    public func whiteBalanceSample(_ whiteBalance: CameraWhiteBalance?) throws -> WhiteBalanceSample {
        let developed = try negative(whiteBalance: whiteBalance, longestEdge: WhiteBalanceSample.longEdge)
        guard let clipLevel = developed.clipLevel else { throw EmulsionError.unsupportedPhoto }
        let floats = Kernels.floats(developed.image)
        let pixels = stride(from: 0, to: floats.count, by: 4).map { SIMD3(floats[$0], floats[$0 + 1], floats[$0 + 2]) }
        return WhiteBalanceSample(
            pixels: pixels, width: Int(developed.size.width), height: Int(developed.size.height), clipLevel: clipLevel,
            whiteBalance: whiteBalance?.clamped())
    }
}
