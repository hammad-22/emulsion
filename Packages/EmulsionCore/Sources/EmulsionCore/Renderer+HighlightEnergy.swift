import CoreImage
import Foundation
import simd

/// The measured clipped-highlight energy in the film render (MOV-158); see docs/ENGINE.md, "Measured clipped highlights".
extension Renderer {
    /// Below this many stops a pixel counts as getting nothing from the map: 0.01 stops adds 0.7% of its clipped light.
    static let measuredStopsFloor = 0.01

    /// What the film's true light and halation's measured source read: the negative's map, its clipped light (a preview's
    /// attached measured one, else the developed light's own) and that developed light; nil outside the film process or
    /// without a map or a clip level, so the render is exactly the one without.
    func measuredHighlights(of negative: Negative, _ a: Adjustments) throws -> MeasuredHighlights? {
        guard usesHighlightEnergy(negative, a), let map = negative.highlightEnergy, let clipLevel = negative.clipLevel else {
            return nil
        }
        let light = try negative.clippedHighlights?.light ?? kernels.clippedLight(of: negative.image, clipLevel: clipLevel)
        return MeasuredHighlights(
            map: map, light: light, clippedScene: negative.image, estimateScale: Halation.maxReturn / measuredMaxReturn,
            fullSizeLight: negative.clippedHighlights?.fullSizeLight)
    }

    /// The render of `negative` under `a` reads its measured map: the film process, a map and a clip level.
    func usesHighlightEnergy(_ negative: Negative, _ a: Adjustments) -> Bool {
        a.process == .film && negative.highlightEnergy != nil && (negative.clipLevel ?? 0) > 0
    }

    /// Halation's largest return for `negative`: `measuredMaxReturn` when its render reads a measured map (the clipped
    /// light then has its true energy), else `Halation.maxReturn`, calibrated with the estimate's assumed energy.
    func maxReturn(for negative: Negative, _ a: Adjustments) -> Double {
        usesHighlightEnergy(negative, a) ? measuredMaxReturn : Halation.maxReturn
    }

    /// Where `negative`'s halation takes its clipped light's energy from under `adjustments`: measured, a lower bound
    /// (measured or estimated, whichever source is larger), or nothing (unmatched). Rendered at most
    /// `HighlightEnergyMap.maxLongEdge` pixels long, with the full-size clipped light averaged down. Nil without a map
    /// or a clip level.
    public func highlightEnergyReport(for negative: Negative, adjustments: Adjustments) throws -> HighlightEnergyReport? {
        let a = adjustments.clamped()
        guard let map = negative.highlightEnergy, let clipLevel = negative.clipLevel, clipLevel > 0 else { return nil }
        let full = negative.image
        let toOrigin = CGAffineTransform(translationX: -full.extent.minX, y: -full.extent.minY)
        let fullLight = try (negative.clippedHighlights?.light ?? kernels.clippedLight(of: full, clipLevel: clipLevel))
            .transformed(by: toOrigin)
        let longEdge = CGFloat(HighlightEnergyMap.maxLongEdge)
        let reducedScene = negative.resized(longestEdge: longEdge).image
        let scene = reducedScene.transformed(
            by: CGAffineTransform(translationX: -reducedScene.extent.minX, y: -reducedScene.extent.minY))
        let extent = scene.extent
        let scale = extent.width / full.extent.width
        let light = scale < 1 ? try kernels.tentAveraged(fullLight, factor: Double(1 / scale)).cropped(to: extent) : fullLight
        let exposure: [Any] = CIVector.rows(of: a.model.sensitivity) + [a.printSaturation]
        let mapImage = map.image(over: extent)
        let measured = MeasuredHighlights(
            map: map, light: light, clippedScene: scene, estimateScale: Halation.maxReturn / measuredMaxReturn,
            fullSizeLight: scale < 1 ? fullLight : nil)
        let measuredSource = try kernels.run(kernels.halationSource, extent, [try kernels.trueLight(measured)] + exposure)
        var estimatedSource: CIImage?
        if map.hasLowerBounds, a.usesClippedHighlightEstimate,
            let energy = Halation.highlightEnergy(stops: a.highlightEnergyStops, clipLevel: clipLevel)
        {
            let highlights = try kernels.clippedHighlights(of: scene, clipLevel: clipLevel, light: light)
            estimatedSource = try kernels.lowerBoundEstimate(measured, (energy, highlights), exposure: exposure)
        }
        return Self.report(
            clippedLight: Kernels.floats(light), map: Kernels.floats(mapImage), measured: Kernels.floats(measuredSource),
            estimated: estimatedSource.map(Kernels.floats))
    }

    /// The report from per-pixel float RGBA readbacks of the clipped light, the sampled map and the two sources.
    static func report(clippedLight: [Float], map: [Float], measured: [Float], estimated: [Float]?) -> HighlightEnergyReport {
        var (total, measuredShare, lowerMeasured, lowerEstimated, unmatched, maxStops) = (0.0, 0.0, 0.0, 0.0, 0.0, 0.0)
        for i in stride(from: 0, to: clippedLight.count, by: 4) {
            let energy = Double(max(clippedLight[i], clippedLight[i + 1], clippedLight[i + 2], 0))
            guard energy > 0 else { continue }
            let stops = Double(max(map[i], map[i + 1], map[i + 2]))
            let share = Double(map[i + 3])
            total += energy
            maxStops = max(maxStops, stops)
            let estimateWins = estimated.map { e in (0..<3).contains { e[i + $0] > measured[i + $0] } } ?? false
            if estimateWins { lowerEstimated += energy * share } else { lowerMeasured += energy * share }
            if stops > measuredStopsFloor { measuredShare += energy * (1 - share) } else { unmatched += energy * (1 - share) }
        }
        guard total > 0 else {
            return HighlightEnergyReport(measured: 0, lowerBoundUsingMeasurement: 0, lowerBoundUsingEstimate: 0, unmatched: 0, maxStops: 0)
        }
        return HighlightEnergyReport(
            measured: measuredShare / total, lowerBoundUsingMeasurement: lowerMeasured / total,
            lowerBoundUsingEstimate: lowerEstimated / total, unmatched: unmatched / total, maxStops: maxStops)
    }
}
