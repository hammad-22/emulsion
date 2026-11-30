import CoreImage
import Foundation

/// The highlight energy map's cells as `Kernels.highlightEnergyCells` builds them: the 3×3-smoothed sums A = w_T·T,
/// B = w_S·S and (U, V, w_S·max S) as `HighlightEnergyMap.measured` defines them, and the cell values.
struct HighlightEnergyCells {
    let trueSums: HighlightEnergyMap.Plane
    let sceneSums: HighlightEnergyMap.Plane
    let weights: HighlightEnergyMap.Plane
    /// RGBA per cell, top row first: stops r, g, b and the lower-bound share.
    let values: [Float]
    let imageWidth: Int
    let imageHeight: Int
}

/// A negative's measured highlight energy map, its clipped light (`highlightClippedLight`, a preview's measured one when
/// attached) at the image's size and the developed (clipped) light it came from: what the film's true light and
/// halation's measured source read (MOV-158).
struct MeasuredHighlights {
    let map: HighlightEnergyMap
    let light: CIImage
    let clippedScene: CIImage
    /// The look's estimated source, where it raises a lower bound, times `Halation.maxReturn` over the render's return:
    /// its assumed energy was calibrated with `maxReturn`, so this keeps its glow what the estimate path gives.
    let estimateScale: Double
    /// A preview's full-size clipped light, which `light` was averaged down from: the measured light is added at that
    /// size (`Kernels.trueLight(of:stops:)`). Nil at full size or without one.
    var fullSizeLight: CIImage? = nil
}

extension Kernels {
    /// Float working format for the map's sums, which half float would round to 3 significant digits. Caching, like the
    /// renderer's context (MOV-147); callers pass rendered buffers, never a lazy RAW decode.
    static let measurementContext = CIContext(options: [
        .workingColorSpace: Renderer.workingSpace, .workingFormat: CIFormat.RGBAf, .cacheIntermediates: true,
    ])

    /// The highlight energy map of `scene` measured against `trueLight` (registered, same extent and working space),
    /// with `saturated` (any channel over 0.5) where the measurement hit its ceiling: the GPU build of
    /// `HighlightEnergyMap.measured`, read back.
    func highlightEnergyMap(
        scene: CIImage, trueLight: CIImage, saturated: CIImage, clipLevel: Double, source: HighlightEnergyMap.Source,
        ceilingStops: Double
    ) throws -> HighlightEnergyMap {
        let cells = try highlightEnergyCells(scene: scene, trueLight: trueLight, saturated: saturated, clipLevel: clipLevel)
        let statistics = HighlightEnergyMap.cellMap(
            trueSums: cells.trueSums, sceneSums: cells.sceneSums, weights: cells.weights, imageWidth: cells.imageWidth,
            imageHeight: cells.imageHeight, source: source, ceilingStops: ceilingStops)
        return HighlightEnergyMap(
            width: statistics.width, height: statistics.height, imageWidth: cells.imageWidth, imageHeight: cells.imageHeight,
            values: cells.values, source: source, ceilingStops: ceilingStops, clippedShare: statistics.clippedShare,
            lowerBoundShare: statistics.lowerBoundShare, unmatchedShare: statistics.unmatchedShare)
    }

    /// The map's cells before its statistics: the smoothed sums (bottom row first) and the cell values (top row first).
    func highlightEnergyCells(scene: CIImage, trueLight: CIImage, saturated: CIImage, clipLevel: Double) throws
        -> HighlightEnergyCells
    {
        let extent = scene.extent
        guard trueLight.extent == extent, saturated.extent == extent, !extent.isEmpty, !extent.isInfinite else {
            throw EmulsionError.renderFailed
        }
        let toOrigin = CGAffineTransform(translationX: -extent.minX, y: -extent.minY)
        let (s, t, mask) = (scene.transformed(by: toOrigin), trueLight.transformed(by: toOrigin), saturated.transformed(by: toOrigin))
        let frame = CGRect(origin: .zero, size: extent.size)
        let energy = CIVector(Halation.clippedRange(clipLevel: clipLevel))
        let (imageWidth, imageHeight) = (Int(extent.width), Int(extent.height))
        let factor = Double(HighlightEnergyMap.blockSize(width: imageWidth, height: imageHeight))
        func cells(_ perPixel: CIImage) throws -> CIImage {
            try cellTent(factor > 1 ? tentAveraged(perPixel, factor: factor) : perPixel)
        }
        let trueSums = try cells(run(highlightClippedLight, frame, [t, energy]))
        let sceneSums = try cells(run(highlightClippedLight, frame, [s, energy]))
        let weights = try cells(run(highlightMeasureWeights, frame, [s, t, mask, energy]))
        let limits = CIVector(x: HighlightEnergyMap.maxStops, y: HighlightEnergyMap.emptyEnergy, z: 0, w: 0)
        let cellValues = try run(highlightEnergyCells, sceneSums.extent, [trueSums, sceneSums, weights, limits])
        defer { Self.measurementContext.clearCaches() }
        return HighlightEnergyCells(
            trueSums: Self.plane(trueSums), sceneSums: Self.plane(sceneSums), weights: Self.plane(weights),
            values: Self.floats(cellValues), imageWidth: imageWidth, imageHeight: imageHeight)
    }

    /// `cells` (opaque, at the origin) averaged with their neighbours by the 3×3 tent (kernel `highlightCellTent`).
    private func cellTent(_ cells: CIImage) throws -> CIImage {
        let frame = cells.extent
        guard
            let smoothed = highlightCellTent.apply(
                extent: frame, roiCallback: { _, rect in rect.insetBy(dx: -1, dy: -1).intersection(frame) },
                arguments: [cells, CIVector(cgRect: frame)])
        else { throw EmulsionError.renderFailed }
        return smoothed
    }

    /// The true light of `measured`'s clipped scene: its clipped light brought back up by the map's stops (kernel
    /// `highlightTrueLight`), what the film is exposed to.
    func trueLight(_ measured: MeasuredHighlights) throws -> CIImage {
        try trueLight(of: measured, stops: measured.map.image(over:))
    }

    /// `measured`'s clipped scene with its clipped light brought back up by `stops` (made over a given extent). With a
    /// preview's full-size clipped light, the added light c·(2^stops − 1) is made at that size and averaged down as the
    /// clipped light was (`fitted`), so a preview adds the energy the full size adds: stops are a log, so sampling them
    /// at the preview loses a small lamp's energy beside empty cells, and spreading their largest takes a noisy edge
    /// cell's (`MeasuredPreviewConservationTests`).
    func trueLight(of measured: MeasuredHighlights, stops: (CGRect) -> CIImage) throws -> CIImage {
        let scene = measured.clippedScene
        guard let full = measured.fullSizeLight, full.extent.width > scene.extent.width else {
            return try trueLight(of: scene, light: measured.light, stops: stops(scene.extent))
        }
        let added = try fitted(trueLight(of: Self.constant(0, over: full.extent), light: full, stops: stops(full.extent)), to: scene.extent)
        // 1 stop: 2^1 − 1 = 1, so the kernel adds the averaged light as it is.
        return try trueLight(of: scene, light: added, stops: Self.constant(1, over: scene.extent))
    }

    /// `value` in rgb, alpha 1, over `extent`, with no color space.
    static func constant(_ value: Float, over extent: CGRect) -> CIImage {
        let pixel: [Float] = [value, value, value, 1]
        return CIImage(
            bitmapData: pixel.withUnsafeBytes { Data($0) }, bytesPerRow: 4 * MemoryLayout<Float>.size, size: CGSize(width: 1, height: 1),
            format: .RGBAf, colorSpace: nil
        ).clampedToExtent().cropped(to: extent)
    }

    /// `scene` with its clipped `light` brought back up by `stops` (rgb, over its extent), capped at `Halation.maxTrueLight`.
    func trueLight(of scene: CIImage, light: CIImage, stops: CIImage) throws -> CIImage {
        try run(highlightTrueLight, scene.extent, [scene, light, stops, Halation.maxTrueLight])
    }

    /// The halation source of `trueLight` (`trueLight(_:)` of `measured`); where the map is only a lower bound and the
    /// look has an `estimate` (of the clipped scene), the larger of it and the estimated source (`halationSourceLowerBound`).
    func measuredHalationSource(
        of trueLight: CIImage, _ measured: MeasuredHighlights, exposure: [Any],
        estimate: (energy: SIMD4<Double>, highlights: ClippedHighlights)?
    ) throws -> CIImage {
        let source = try run(halationSource, trueLight.extent, [trueLight] + exposure)
        guard measured.map.hasLowerBounds, let estimate else { return source }
        let estimated = try lowerBoundEstimate(measured, estimate, exposure: exposure)
        return try run(halationSourceLowerBound, trueLight.extent, [source, estimated, measured.map.image(over: trueLight.extent)])
    }

    /// The estimated halation source of `measured`'s clipped scene where its map is a lower bound, times its
    /// `estimateScale`: capped, per layer, at the source its lower-bound ceiling's stops would give
    /// (`Halation.cappedEstimate`), when the map has a ceiling.
    func lowerBoundEstimate(
        _ measured: MeasuredHighlights, _ estimate: (energy: SIMD4<Double>, highlights: ClippedHighlights), exposure: [Any]
    ) throws -> CIImage {
        let (scene, map, scale) = (measured.clippedScene, measured.map, measured.estimateScale)
        let unscaled = try estimatedHalationSource(of: scene, estimate, exposure: exposure)
        let estimated =
            scale == 1
            ? unscaled
            : unscaled.applyingFilter(
                "CIColorMatrix",
                parameters: [
                    "inputRVector": CIVector(x: scale, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: scale, z: 0, w: 0),
                    "inputBVector": CIVector(x: 0, y: 0, z: scale, w: 0),
                ])
        guard map.lowerBoundCeilingStops != nil else { return estimated }
        let ceiling = try trueLight(of: measured) { map.lowerBoundCeilingImage(over: $0) ?? .empty() }
        let capped = try run(halationSource, scene.extent, [ceiling] + exposure)
        return estimated.applyingFilter("CIMinimumCompositing", parameters: [kCIInputBackgroundImageKey: capped])
    }

    /// The halation source of `scene` boosted by the clipped-highlight estimate (kernel `halationSourceClipped`).
    func estimatedHalationSource(
        of scene: CIImage, _ estimate: (energy: SIMD4<Double>, highlights: ClippedHighlights), exposure: [Any]
    ) throws -> CIImage {
        try run(
            halationSourceClipped, scene.extent,
            [scene, estimate.highlights.light, estimate.highlights.surround] + exposure
                + [CIVector(estimate.energy)] + Halation.evidenceArguments.map(CIVector.init))
    }

    /// `image` (at the origin) read back as float RGBA, top row first, through the float context.
    static func floats(_ image: CIImage) -> [Float] {
        let (width, height) = (Int(image.extent.width), Int(image.extent.height))
        var pixels = [Float](repeating: 0, count: width * height * 4)
        measurementContext.render(
            image, toBitmap: &pixels, rowBytes: width * 4 * MemoryLayout<Float>.size, bounds: image.extent, format: .RGBAf,
            colorSpace: nil)
        return pixels
    }

    /// The rgb of `image` (at the origin) as a bottom-row-first plane.
    private static func plane(_ image: CIImage) -> HighlightEnergyMap.Plane {
        let (width, height) = (Int(image.extent.width), Int(image.extent.height))
        let pixels = floats(image)
        var values = [SIMD3<Double>](repeating: .zero, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                let i = ((height - 1 - y) * width + x) * 4
                values[y * width + x] = SIMD3(Double(pixels[i]), Double(pixels[i + 1]), Double(pixels[i + 2]))
            }
        }
        return HighlightEnergyMap.Plane(values: values, width: width, height: height)
    }
}
