import Foundation

/// A stock's grain structure (MOV-162): how the density noise clumps and how its strength follows exposure, on top of
/// the datasheet granularity (`Grain`). From the stock file's optional `grain` section; see docs/FILM-THEORY.md §6.2.
public struct GrainStructure: Codable, Sendable, Equatable {
    /// Dye-cloud clump σ at grain size 1, film µm.
    public var fineSigmaMicrometres: Double
    /// Smooth blotch terms (cubic B-spline lattice noise): cell size in film µm, per term.
    public var cellMicrometres: [Double]
    /// Each blotch term's share of the per-pixel noise variance at `referencePitchMicrometres`; the rest is fine grain.
    public var cellShares: [Double]
    /// Pixel pitch on the film (µm) at which the shares hold; the blotch terms keep their amplitude per film area.
    public var referencePitchMicrometres: Double
    /// Factor on σ at each of the kernel's 8 table knots, by layer log10 exposure relative to mid-gray (ascending).
    public var toneLogExposure: [Double]
    public var toneFactor: [Double]
    /// Where the values come from (measured on scans, sourced, or artistic).
    public var provenance: String

    /// Two blotch terms and eight tone knots, as the kernels take them.
    static let cellCount = 2, toneKnotCount = 8

    var isValid: Bool {
        let shares = cellShares.reduce(0, +)
        return fineSigmaMicrometres >= 0 && cellMicrometres.count == Self.cellCount && cellShares.count == Self.cellCount
            && cellMicrometres.allSatisfy { $0 > 0 } && cellShares.allSatisfy { $0 >= 0 } && shares < 1
            && referencePitchMicrometres > 0 && toneLogExposure.count == Self.toneKnotCount
            && toneFactor.count == Self.toneKnotCount && toneFactor.allSatisfy { $0 >= 0 }
            && zip(toneLogExposure, toneLogExposure.dropFirst()).allSatisfy { $0 < $1 }
    }

    /// The fine grain's share of the per-pixel variance at the reference pitch.
    var fineShare: Double { 1 - cellShares.reduce(0, +) }

    /// The tone factor at a log10 exposure: piecewise linear through the knots, held at the ends.
    func toneFactor(atLogExposure x: Double) -> Double {
        guard let first = toneLogExposure.first, let last = toneLogExposure.last else { return 1 }
        if x <= first { return toneFactor[0] }
        if x >= last { return toneFactor[toneFactor.count - 1] }
        let i = toneLogExposure.lastIndex { $0 <= x } ?? 0
        let t = (x - toneLogExposure[i]) / (toneLogExposure[i + 1] - toneLogExposure[i])
        return toneFactor[i] + (toneFactor[i + 1] - toneFactor[i]) * t
    }
}
