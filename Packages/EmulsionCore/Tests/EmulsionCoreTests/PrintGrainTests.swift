import CoreImage
import EmulsionFixtures
import Foundation
import Testing
import simd

@testable import EmulsionCore

/// The looks' grain (`Kernels.printGrain`, main's grain restored 15 Nov 2026, docs/DECISIONS.md).
struct PrintGrainTests {
    private static let (width, height) = (1200, 900)

    /// Display luma of a flat neutral patch `stops` from mid-gray with grain `amount` and `seed`, centre 400 × 400.
    private static func luma(stops: Double, amount: Double, seed: Double) throws -> [Double] {
        var a = Adjustments.neutral
        (a.grain, a.seed) = (amount, seed)
        let image = try EmulsionTestCase.render(GrainMeasurement.flat(stops: stops, width: width, height: height), a)
        return GrainMeasurement.linearCrop(image, x: 400, y: 250, size: 400).map { EmulsionTestCase.luma(GrainMeasurement.codes($0)) }
    }

    @Test func grainZeroIsTheCleanRender() throws {
        let clean = try EmulsionTestCase.render(GrainMeasurement.flat(stops: 0, width: Self.width, height: Self.height), .neutral)
        var a = Adjustments.neutral
        a.seed = 9
        let zero = try EmulsionTestCase.render(GrainMeasurement.flat(stops: 0, width: Self.width, height: Self.height), a)
        #expect(EmulsionTestCase.codes(zero) == EmulsionTestCase.codes(clean))
    }

    @Test func sameSeedSameGrain() throws {
        #expect(try Self.luma(stops: 0, amount: 0.35, seed: 12) == Self.luma(stops: 0, amount: 0.35, seed: 12))
    }

    /// Photo seeds run to 2^23; neighbouring seeds must give independent grain (the float hash used to lose the
    /// fraction of seed·k there).
    @Test(arguments: [(3.0, 4.0), (4_000_000.0, 4_000_001.0), (8_388_606.0, 8_388_607.0)])
    func neighbouringSeedsGiveIndependentGrain(seeds: (Double, Double)) throws {
        let clean = try Self.luma(stops: 0, amount: 0, seed: 0)
        let a = zip(try Self.luma(stops: 0, amount: 0.35, seed: seeds.0), clean).map { $0 - $1 }
        let b = zip(try Self.luma(stops: 0, amount: 0.35, seed: seeds.1), clean).map { $0 - $1 }
        let r = GrainMeasurement.correlation(a, b)
        #expect(abs(r) < 0.05, "seeds \(seeds): r \(r)")
    }

    /// Strongest in the midtones (the envelope on cube-root lightness): mid-gray carries more grain than a deep shadow
    /// or a near-white highlight. Measured σ codes: shadow 0.33, mid-gray 1.57, highlight 0.18 (1200 px, grain 0.35).
    @Test func grainIsStrongestInTheMidtones() throws {
        func sd(_ stops: Double) throws -> Double { GrainMeasurement.standardDeviation(try Self.luma(stops: stops, amount: 0.35, seed: 5)) }
        let (shadow, mid, highlight) = (try sd(-6), try sd(0), try sd(3.5))
        print(String(format: "PRINT GRAIN σ codes: shadow %.2f, mid-gray %.2f, highlight %.2f", shadow, mid, highlight))
        #expect(mid > 2 * shadow)
        #expect(mid > 1.5 * highlight)
    }
}
