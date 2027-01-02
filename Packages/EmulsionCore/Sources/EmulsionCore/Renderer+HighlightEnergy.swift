import CoreImage
import Foundation
import simd

/// The measured clipped-highlight energy in the film render (MOV-158); see docs/ENGINE.md, "Measured clipped highlights".
extension Renderer {
    /// A pixel counts as getting nothing from the map when it adds under 2^0.01 − 1 (0.7%) of its clipped light.
    static let measuredStopsFloor = 0.01

    /// What the film's true light and halation's measured source read: the negative's map, its clipped light (a preview's
    /// attached measured one, else the developed light's own), that developed light and the map's light transform; nil
    /// outside the film process or without a map or a clip level, so the render is exactly the one without.
    func measuredHighlights(of negative: Negative, _ a: Adjustments) throws -> MeasuredHighlights? {
        guard usesHighlightEnergy(negative, a), let map = negative.highlightEnergy, let clipLevel = negative.clipLevel else {
            return nil
        }
        let light = try negative.clippedHighlights?.light ?? kernels.clippedLight(of: negative.image, clipLevel: clipLevel)
        return MeasuredHighlights(
            map: map, light: light, clippedScene: negative.image, lightTransform: Self.lightTransform(negative, clipLevel: clipLevel),
            energy: Halation.clippedRange(clipLevel: clipLevel), estimateScale: Halation.maxReturn / measuredMaxReturn,
            fullSizeLight: negative.clippedHighlights?.fullSizeLight, colorMixer: a.colorMixer)
    }

    /// The map's light (relative to the clip level) → `negative`'s working-space light: the clip level × its white-balance
    /// transform.
    static func lightTransform(_ negative: Negative, clipLevel: Double) -> simd_double3x3 {
        clipLevel * (negative.whiteBalanceTransform?.matrix ?? matrix_identity_double3x3)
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
    /// (measured or estimated, whichever source is larger), or nothing (unmatched), and the white-balance transform it
    /// carried the map with. Rendered at most `HighlightEnergyMap.maxLongEdge` pixels long, with the full-size clipped
    /// light averaged down. Nil without a map or a clip level.
    public func highlightEnergyReport(for negative: Negative, adjustments: Adjustments) throws -> HighlightEnergyReport? {
        let a = adjustments.clamped()
        guard let map = negative.highlightEnergy, let clipLevel = negative.clipLevel, clipLevel > 0 else { return nil }
        let full = negative.image
        let toOrigin = CGAffineTransform(translationX: -full.extent.minX, y: -full.extent.minY)
        let own = try negative.clippedHighlights ?? kernels.clippedHighlights(of: full, clipLevel: clipLevel)
        let fullLight = own.light.transformed(by: toOrigin)
        let longEdge = CGFloat(HighlightEnergyMap.maxLongEdge)
        let reducedScene = negative.resized(longestEdge: longEdge).image
        let scene = reducedScene.transformed(
            by: CGAffineTransform(translationX: -reducedScene.extent.minX, y: -reducedScene.extent.minY))
        let extent = scene.extent
        let scale = extent.width / full.extent.width
        let light = scale < 1 ? try kernels.tentAveraged(fullLight, factor: Double(1 / scale)).cropped(to: extent) : fullLight
        let exposure: [Any] = CIVector.rows(of: a.model.sensitivity) + [a.printSaturation]
        let mapImage = map.image(over: extent)
        let transform = negative.whiteBalanceTransform ?? .identity
        let measured = MeasuredHighlights(
            map: map, light: light, clippedScene: scene, lightTransform: Self.lightTransform(negative, clipLevel: clipLevel),
            energy: Halation.clippedRange(clipLevel: clipLevel), estimateScale: Halation.maxReturn / measuredMaxReturn,
            fullSizeLight: scale < 1 ? fullLight : nil, colorMixer: a.colorMixer)
        let added = try kernels.addedLight(of: measured, measuredLight: map.image(over:))
        let halationLight = try kernels.halationLight(of: kernels.trueLight(measured), measured)
        let measuredSource = try kernels.run(kernels.halationSource, extent, [halationLight] + exposure)
        var estimatedSource: CIImage?
        if map.hasLowerBounds, a.usesClippedHighlightEstimate,
            let energy = Halation.highlightEnergy(stops: a.highlightEnergyStops, clipLevel: clipLevel)
        {
            let highlights = ClippedHighlights(
                light: light, surround: own.surround.stretched(to: extent), colorMixer: a.colorMixer)
            estimatedSource = try kernels.lowerBoundEstimate(measured, (energy, highlights), exposure: exposure)
        }
        return try Self.report(
            clippedLight: Kernels.floats(light), map: Kernels.floats(mapImage), added: Kernels.floats(added),
            measured: Kernels.floats(measuredSource), estimated: estimatedSource.map(Kernels.floats), transform: transform)
    }

    /// The report from per-pixel float RGBA readbacks of the clipped light, the sampled map, the light it adds and the two
    /// sources; `transform` carried the map's light to the develop.
    static func report(
        clippedLight: [Float], map: [Float], added: [Float], measured: [Float], estimated: [Float]?, transform: WhiteBalanceTransform
    ) -> HighlightEnergyReport {
        var (total, measuredShare, lowerMeasured, lowerEstimated, unmatched, maxStops) = (0.0, 0.0, 0.0, 0.0, 0.0, 0.0)
        let floor = exp2(measuredStopsFloor) - 1
        for i in stride(from: 0, to: clippedLight.count, by: 4) {
            let energy = Double(max(clippedLight[i], clippedLight[i + 1], clippedLight[i + 2], 0))
            guard energy > 0 else { continue }
            let light = transform.matrix * SIMD3(Double(map[i]), Double(map[i + 1]), Double(map[i + 2]))
            let share = Double(map[i + 3])
            total += energy
            maxStops = max(maxStops, HighlightEnergyMap.stopsOverClip(light))
            let estimateWins = estimated.map { e in (0..<3).contains { e[i + $0] > measured[i + $0] } } ?? false
            if estimateWins { lowerEstimated += energy * share } else { lowerMeasured += energy * share }
            let adds = Double(max(added[i], added[i + 1], added[i + 2])) > floor * energy
            if adds { measuredShare += energy * (1 - share) } else { unmatched += energy * (1 - share) }
        }
        guard total > 0 else {
            return HighlightEnergyReport(
                measured: 0, lowerBoundUsingMeasurement: 0, lowerBoundUsingEstimate: 0, unmatched: 0, maxStops: 0,
                whiteBalanceTransform: transform)
        }
        return HighlightEnergyReport(
            measured: measuredShare / total, lowerBoundUsingMeasurement: lowerMeasured / total,
            lowerBoundUsingEstimate: lowerEstimated / total, unmatched: unmatched / total, maxStops: maxStops,
            whiteBalanceTransform: transform)
    }
}
