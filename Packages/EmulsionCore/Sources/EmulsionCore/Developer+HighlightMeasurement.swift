import CoreImage
import Foundation
import ImageIO

/// Measuring how far a photo's clipped lights went over the clip (MOV-158), once per photo and off the preview path.
/// See docs/ENGINE.md, "Measured clipped highlights".
extension Developer {
    /// The map of the RAW `main` measured from `darkFrames`, captured right after it: every frame is developed at
    /// `HighlightMeasurer.measurementLongEdge` with the main frame's as-shot white balance and exposure anchor, so all
    /// share one scale up to each file's BaselineExposure. Nil when `main` is not RAW, has no clip level, or there are
    /// no dark frames; throws when a dark frame is not RAW.
    public func measureHighlights(
        main: Data, darkFrames: [DarkFrame], unmatched policy: UnmatchedPolicy = .measuredBest
    ) throws -> HighlightMeasurement? {
        try measureHighlights(main: main, darkFrames: darkFrames, unmatched: policy, whiteBalance: nil)
    }

    /// As above, every frame developed at `whiteBalance` (nil: the main frame's as shot); tests compare the two.
    func measureHighlights(
        main: Data, darkFrames: [DarkFrame], unmatched policy: UnmatchedPolicy, whiteBalance: CameraWhiteBalance?
    ) throws -> HighlightMeasurement? {
        let start = ContinuousClock.now
        let longEdge = HighlightMeasurer.measurementLongEdge
        guard !darkFrames.isEmpty, let decoder = try rawDecoder(main, maxDimension: longEdge) else { return nil }
        let negative = try decoder.negative(whiteBalance: whiteBalance)
        guard let clipLevel = negative.clipLevel, clipLevel > 0 else { return nil }
        let frames = try darkFrames.map { dark in
            guard let darkDecoder = try rawDecoder(dark.data, maxDimension: longEdge, exposureAnchorStops: negative.exposureAnchorStops)
            else { throw EmulsionError.unsupportedPhoto }
            let developed = try darkDecoder.negative(whiteBalance: whiteBalance ?? negative.asShotWhiteBalance)
            guard let darkClipLevel = developed.clipLevel else { throw EmulsionError.unsupportedPhoto }
            return HighlightMeasurer.Frame(image: developed.image, clipLevel: darkClipLevel, nominalStops: dark.exposureStops)
        }
        let fullLongEdge = Self.pixelLongEdge(ofRAW: main) ?? max(negative.size.width, negative.size.height)
        let result = try HighlightMeasurer(kernels: kernels).measure(
            main: HighlightMeasurer.Frame(image: negative.image, clipLevel: clipLevel, nominalStops: 0), darkFrames: frames,
            unmatched: policy, fullSizeScale: fullLongEdge / max(negative.size.width, negative.size.height))
        let report = try HighlightMeasurementReport(
            result.map, shares: result.shares, darkFrames: result.darkFrames, policy: policy, gainMap: nil, since: start)
        return HighlightMeasurement(map: result.map, report: report)
    }

    /// The map of an HDR still's clipped highlights from its gain map: the SDR rendition's scene estimate S (as `develop`
    /// makes it) against T = S × the gain map's per-channel ratio, flagged where the ratio reached the file's headroom.
    /// Display-referred headroom the camera chose to show, so a lower bound on scene light. Nil without a gain map.
    public func measureHighlights(gainMapIn data: Data) throws -> HighlightMeasurement? {
        let start = ContinuousClock.now
        guard let headroom = try GainMapHeadroom.read(from: data) else { return nil }
        guard let still = CIImage(data: data, options: Self.displayReferredDecodeOptions) else { throw EmulsionError.unsupportedPhoto }
        let scene = try sceneFromDisplay(Self.normalized(still))
        guard let clipLevel = scene.clipLevel else { throw EmulsionError.unsupportedPhoto }
        let ratio = Self.normalized(headroom.ratio)
        let trueLight = scene.image.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: ratio])
        let extent = scene.image.extent
        let scale = min(1, HighlightMeasurer.measurementLongEdge / max(extent.width, extent.height))
        let measured = CGRect(x: 0, y: 0, width: floor(extent.width * scale), height: floor(extent.height * scale))
        func fitted(_ image: CIImage) -> CIImage { scale < 1 ? image.lanczosScaled(by: scale).cropped(to: measured) : image }
        let cells = try kernels.highlightEnergyCells(
            scene: fitted(scene.image), trueLight: fitted(trueLight), saturated: fitted(Self.normalized(headroom.saturated)),
            clipLevel: clipLevel)
        // The measurement is the same frame, so nothing is unmatched and the policy changes nothing.
        let matched = HighlightMeasurer.matched(cells, clipLevel: clipLevel, policy: .noBoost)
        let map = matched.map(source: .gainMap, ceilingStops: headroom.headroomStops)
        let format: HighlightMeasurementReport.GainMapFormat = headroom.kind == .iso ? .iso : .apple
        let report = try HighlightMeasurementReport(
            map, shares: matched.shares, darkFrames: [], policy: nil, gainMap: (headroom.headroomStops, format), since: start)
        return HighlightMeasurement(map: map, report: report)
    }

    /// The RAW file's own pixel size, long edge, read from its properties without decoding it.
    private static func pixelLongEdge(ofRAW data: Data) -> CGFloat? {
        let hint = [kCGImageSourceTypeIdentifierHint: dngTypeIdentifier] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, hint),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
            let height = properties[kCGImagePropertyPixelHeight] as? NSNumber
        else { return nil }
        return CGFloat(max(width.doubleValue, height.doubleValue))
    }
}

extension HighlightMeasurementReport {
    init(
        _ map: HighlightEnergyMap, shares: HighlightMeasurer.LightShares, darkFrames: [DarkFrameResult], policy: UnmatchedPolicy?,
        gainMap: (headroomStops: Double, format: GainMapFormat)?, since start: ContinuousClock.Instant
    ) throws {
        let bytes = try map.encoded().count
        let elapsed = ContinuousClock.now - start
        self.init(
            source: map.source, ceilingStops: map.ceilingStops, darkFrames: darkFrames, measuredShare: shares.measured,
            matchedShare: shares.matched, lowerBoundShare: shares.lowerBound, unmatchedShare: shares.unmatched,
            unmatchedPolicy: policy, gainMapHeadroomStops: gainMap?.headroomStops, gainMapFormat: gainMap?.format,
            measurementWidth: map.imageWidth, measurementHeight: map.imageHeight, mapBytes: bytes,
            buildMilliseconds: Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15)
    }
}
