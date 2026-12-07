import CoreImage

extension Kernels {
    /// The looks' grain under the lab build's `tuning` (MOV-179): `printGrain` itself at the approved tuning, so those
    /// renders stay bit-identical, else the lab kernel `printGrainLab` with the tuning's arguments.
    func printGrain(_ image: CIImage, amount: Double, seed: Double, tuning: PrintGrainTuning) throws -> CIImage {
        guard tuning != .approved else { return try printGrain(image, amount: amount, seed: seed) }
        let params = Self.printGrainParameters(image.extent, amount: amount, seed: tuning.seed(for: seed), cellScale: tuning.cellScale)
        return try run(printGrainLab, image.extent, [image, params] + Self.printGrainLabShape(tuning))
    }

    /// `printGrainLab`'s arguments after `params`, grouped by meaning: `coarseShape`, `speckShape`, `tone` and `colorHint`
    /// (Emulsion.ci.metal).
    static func printGrainLabShape(_ tuning: PrintGrainTuning) -> [Any] {
        let coarseShape = CIVector(
            x: tuning.coarseWeight, y: PrintGrainTuning.coarseNorm(weight: tuning.coarseWeight, fineWeight: tuning.fineOctaveWeight),
            z: 1 / tuning.coarseScale, w: tuning.coarseKnee)
        let speckShape = CIVector(
            x: tuning.speckBase, y: tuning.speckSpread, z: PrintGrainTuning.speckNorm(spread: tuning.speckSpread, base: tuning.speckBase),
            w: tuning.fineOctaveWeight)
        let tone = CIVector(x: tuning.strength, y: tuning.toneBalance, z: tuning.toneShadowRise, w: tuning.toneHighlightFall)
        return [coarseShape, speckShape, tone, tuning.colorHint]
    }
}
