import CoreImage
import Foundation
import simd

/// The highlight energy map's cells as `Kernels.highlightEnergyCells` builds them: the 3×3-smoothed sums A = w_T·T,
/// B = w_S·S and (U, V, w_S·max S) as `HighlightEnergyMap.measured` defines them, the clip level, and the cell values.
struct HighlightEnergyCells {
    let trueSums: HighlightEnergyMap.Plane
    let sceneSums: HighlightEnergyMap.Plane
    let weights: HighlightEnergyMap.Plane
    /// RGBA per cell, top row first: light r, g, b relative to the clip level and the lower-bound share.
    let values: [Float]
    let clipLevel: Double
    let imageWidth: Int
    let imageHeight: Int
}

/// A negative's measured highlight energy map, its clipped light (`highlightClippedLight`, a preview's measured one when
/// attached) at the image's size, the developed (clipped) light it came from and what carries the map's light to this
/// develop: what the film's true light and halation's measured source read (MOV-158).
struct MeasuredHighlights {
    let map: HighlightEnergyMap
    let light: CIImage
    let clippedScene: CIImage
    /// The map's light (relative to the clip level, at the measurement's white balance) → this develop's working-space
    /// light: the clip level × the white-balance transform (`WhiteBalanceTransform`; identity as shot and for photos
    /// that aren't RAW).
    let lightTransform: simd_double3x3
    /// The clipped weight's range (`Halation.clippedRange`).
    let energy: SIMD4<Double>
    /// The look's estimated source, where it raises a lower bound, times `Halation.maxReturn` over the render's return:
    /// its assumed energy was calibrated with `maxReturn`, so this keeps its glow what the estimate path gives.
    let estimateScale: Double
    /// A preview's full-size clipped light, which `light` was averaged down from: the measured light is added at that
    /// size (`Kernels.addedLight(of:measuredLight:)`). Nil at full size or without one.
    var fullSizeLight: CIImage? = nil
    /// The edit's mixer, applied to the light made here (`Kernels.trueLight`), never to what decides where it clipped.
    var colorMixer = ColorMixer()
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
            trueSums: cells.trueSums, sceneSums: cells.sceneSums, weights: cells.weights, clipLevel: clipLevel,
            imageWidth: cells.imageWidth, imageHeight: cells.imageHeight, source: source, ceilingStops: ceilingStops)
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
        let trueSums = try cells(run(highlightClippedLight, frame, [t, energy, CIVector(Halation.softClipArgument)]))
        let sceneSums = try cells(run(highlightClippedLight, frame, [s, energy, CIVector(Halation.softClipArgument)]))
        let weights = try cells(run(highlightMeasureWeights, frame, [s, t, mask, energy]))
        let limits = CIVector(x: HighlightEnergyMap.maxLight, y: HighlightEnergyMap.emptyEnergy, z: 1 / clipLevel, w: 0)
        let cellValues = try run(highlightEnergyCells, sceneSums.extent, [trueSums, weights, limits])
        defer { Self.measurementContext.clearCaches() }
        return HighlightEnergyCells(
            trueSums: Self.plane(trueSums), sceneSums: Self.plane(sceneSums), weights: Self.plane(weights),
            values: Self.floats(cellValues), clipLevel: clipLevel, imageWidth: imageWidth, imageHeight: imageHeight)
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

    /// The true light of `measured`'s clipped scene: the developed light with its clipped part replaced by the map's
    /// measured light (kernels `highlightAddedLight` and `highlightTrueLight`), what the film is exposed to.
    func trueLight(_ measured: MeasuredHighlights) throws -> CIImage {
        try trueLight(of: measured, measuredLight: measured.map.image(over:))
    }

    /// `measured`'s clipped scene with the light `measuredLight` (relative to the clip level, made over a given extent)
    /// put in where it clipped, capped at `Halation.maxTrueLight`, then color-mixed.
    func trueLight(of measured: MeasuredHighlights, measuredLight: (CGRect) -> CIImage) throws -> CIImage {
        let scene = measured.clippedScene
        let added = try addedLight(of: measured, measuredLight: measuredLight)
        return try colorMixed(run(highlightTrueLight, scene.extent, [scene, added, Halation.maxTrueLight]), measured.colorMixer)
    }

    /// The light the true light adds over `measured`'s clipped scene, w·max(L·q − S′, 0) (`highlightAddedLight`). With a
    /// preview's full-size clipped light it is made at that size and averaged down as the clipped light was (`fitted`),
    /// so a preview adds the light the full size adds: the map sampled at the preview loses a small lamp's light beside
    /// empty cells (`MeasuredPreviewConservationTests`).
    func addedLight(of measured: MeasuredHighlights, measuredLight: (CGRect) -> CIImage) throws -> CIImage {
        let scene = measured.clippedScene
        func added(_ light: CIImage, over extent: CGRect) throws -> CIImage {
            try run(
                highlightAddedLight, extent,
                [light, measuredLight(extent)] + CIVector.rows(of: measured.lightTransform) + [CIVector(measured.energy)])
        }
        guard let full = measured.fullSizeLight, full.extent.width > scene.extent.width else {
            return try added(measured.light, over: scene.extent)
        }
        return try fitted(added(full, over: full.extent), to: scene.extent)
    }

    /// `trueLight` (`trueLight(_:)` of `measured`, maybe with a light leak) with the light the darkest frame missed where
    /// it saturated too (`HighlightEnergyMap.saturatedLiftImage(over:)`): what halation reads, never the film's exposure.
    func halationLight(of trueLight: CIImage, _ measured: MeasuredHighlights) throws -> CIImage {
        guard measured.map.liftsSaturatedLight else { return trueLight }
        let missed = try addedLight(of: measured, measuredLight: measured.map.saturatedLiftImage(over:))
        return try run(highlightTrueLight, trueLight.extent, [trueLight, missed, Halation.maxTrueLight])
    }

    /// The halation source of `trueLight`'s `halationLight`; where the map is only a lower bound and the look has an
    /// `estimate` (of the clipped scene), the larger of it and the estimated source (`halationSourceLowerBound`).
    func measuredHalationSource(
        of trueLight: CIImage, _ measured: MeasuredHighlights, exposure: [Any],
        estimate: (energy: SIMD4<Double>, highlights: ClippedHighlights)?, lit: SIMD4<Double> = Halation.litArgument
    ) throws -> CIImage {
        let source = try run(halationSource, trueLight.extent, [halationLight(of: trueLight, measured)] + exposure)
        guard measured.map.hasLowerBounds, let estimate else { return source }
        let estimated = try lowerBoundEstimate(measured, estimate, exposure: exposure, lit: lit)
        return try run(halationSourceLowerBound, trueLight.extent, [source, estimated, measured.map.image(over: trueLight.extent)])
    }

    /// The estimated halation source of `measured`'s clipped scene where its map is a lower bound, times its
    /// `estimateScale`: capped, per layer, at the source its lower-bound ceiling's stops would give
    /// (`Halation.cappedEstimate`), when the map has a ceiling.
    func lowerBoundEstimate(
        _ measured: MeasuredHighlights, _ estimate: (energy: SIMD4<Double>, highlights: ClippedHighlights), exposure: [Any],
        lit: SIMD4<Double> = Halation.litArgument
    ) throws -> CIImage {
        let (map, scale) = (measured.map, measured.estimateScale)
        let scene = try colorMixed(measured.clippedScene, measured.colorMixer)
        let unscaled = try estimatedHalationSource(of: scene, estimate, exposure: exposure, lit: lit)
        let estimated = scale == 1 ? unscaled : unscaled.lightScaled(by: scale)
        guard map.lowerBoundCeilingStops != nil else { return estimated }
        let ceiling = try trueLight(of: measured) { map.lowerBoundCeilingImage(over: $0) ?? .empty() }
        let capped = try run(halationSource, scene.extent, [ceiling] + exposure)
        return estimated.applyingFilter("CIMinimumCompositing", parameters: [kCIInputBackgroundImageKey: capped])
    }

    /// The halation source of `scene` (color-mixed) boosted by the clipped-highlight estimate (kernel
    /// `halationSourceClipped`, with `lit`).
    func estimatedHalationSource(
        of scene: CIImage, _ estimate: (energy: SIMD4<Double>, highlights: ClippedHighlights), exposure: [Any],
        lit: SIMD4<Double> = Halation.litArgument
    ) throws -> CIImage {
        let light = try colorMixed(clippedLight: estimate.highlights.light, estimate.highlights.colorMixer)
        return try run(
            halationSourceClipped, scene.extent,
            [scene, light, estimate.highlights.surround] + exposure
                + [CIVector(estimate.energy), CIVector(lit)])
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
