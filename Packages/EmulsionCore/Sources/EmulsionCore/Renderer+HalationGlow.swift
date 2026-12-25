import CoreImage

extension Renderer {
    /// The halation glow over `scene` (`exposedScene(negative, a)`) under clamped adjustments `a`, from the preview's
    /// cache when it has one.
    func halationGlow(
        _ negative: Negative, scene: CIImage, measured: MeasuredHighlights?, _ a: Adjustments, tuning: HalationTuning
    ) throws -> CIImage {
        func make() throws -> HalationGlow {
            try kernels.halationGlowGrid(
                of: scene, model: a.model, saturation: a.printSaturation,
                estimate: clippedHighlightEstimate(negative, measured: measured, a), measured: measured, tuning: tuning)
        }
        guard let cache = negative.glowCache else { return try make().overImage }
        let key = HalationGlowCache.Key(
            edit: a.glowInputs, tuning: tuning, highlightEnergy: negative.highlightEnergy,
            whiteBalanceTransform: negative.whiteBalanceTransform, measuredMaxReturn: measuredMaxReturn)
        return try cache.glow(for: key, make: make) { glow in
            var rendered = glow
            rendered.cells = try materialized(glow.cells)
            return rendered
        }.overImage
    }

    /// The clipped-highlight estimate halation reads, if the edit uses it: from a preview's attached clipped highlights,
    /// else the clipped scene's own (never the leak's). With a measured map it only raises the map's lower bounds
    /// (MOV-158).
    private func clippedHighlightEstimate(
        _ negative: Negative, measured: MeasuredHighlights?, _ a: Adjustments
    ) throws -> (energy: SIMD4<Double>, highlights: ClippedHighlights)? {
        guard a.usesClippedHighlightEstimate, measured?.map.hasLowerBounds ?? true, let clipLevel = negative.clipLevel,
            let energy = Halation.highlightEnergy(stops: a.highlightEnergyStops, clipLevel: clipLevel)
        else { return nil }
        let highlights =
            try negative.clippedHighlights
            ?? kernels.clippedHighlights(
                of: measured?.clippedScene ?? negative.image, clipLevel: clipLevel, light: measured?.light)
        return (energy, highlights)
    }
}
