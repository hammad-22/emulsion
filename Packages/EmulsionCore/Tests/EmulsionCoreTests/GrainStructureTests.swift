import CoreImage
import EmulsionFixtures
import Foundation
import Testing
import simd

@testable import EmulsionCore

/// Grain structure (MOV-162): fine clumps plus smooth blotches in one generator, and a tone weight on σ.
struct GrainStructureTests {
    static let structure = GrainStructure(
        fineSigmaMicrometres: 1.5, cellMicrometres: [40, 120], cellShares: [0.2, 0.1], referencePitchMicrometres: 10.37,
        toneLogExposure: [-2.4, -1.27, -0.6, -0.27, 0, 0.33, 0.72, 2.4], toneFactor: [1.4, 1.4, 1.38, 1.22, 1, 0.92, 0.53, 0.4],
        provenance: "test")

    /// The blotch term on the GPU equals its CPU copy (B-spline weights over hashed lattice values). Measured: worst 9.6e-7.
    @Test(arguments: [7.5, 23.0])
    func blotchesMatchTheirCPUCopy(cell: Double) throws {
        let (seed, side) = (11.0, 40)
        let extent = CGRect(x: -20, y: -10, width: side, height: side)
        let kernels = EmulsionTestCase.kernels
        let gpu = Fixtures.linear(
            try kernels.run(
                kernels.grainStructureNoise, extent,
                [seed, 0.0, CIVector(x: cell, y: 50, z: 0, w: 0), CIVector(x: 0, y: 1, z: 0, w: 0)]))
        var worst = 0.0
        for row in 0..<side {
            for column in 0..<side {
                let cpu = GrainMeasurement.referenceLattice(
                    x: Double(column - 20) + 0.5, y: Double(row - 10) + 0.5, cell: cell, seed: Float(seed), term: 0)
                worst = max(worst, simd_reduce_max(simd_abs(cpu - gpu[row * side + column])))
            }
        }
        print(String(format: "GRAIN blotches GPU vs CPU, cell %.1f px: worst %.3g", cell, worst))
        #expect(worst <= 1e-4)
    }

    /// Blotches have unit variance and are smooth (neighbouring pixels nearly equal) at a cell of 12 px.
    @Test func blotchesAreUnitVarianceAndSmooth() throws {
        let (width, height) = (768, 512)
        let kernels = EmulsionTestCase.kernels
        let field = Fixtures.linear(
            try kernels.run(
                kernels.grainStructureNoise, CGRect(x: 0, y: 0, width: width, height: height),
                [3.0, 0.0, CIVector(x: 12, y: 50, z: 0, w: 0), CIVector(x: 0, y: 1, z: 0, w: 0)]))
        let red = field.map(\.x)
        let sd = GrainMeasurement.standardDeviation(red)
        let lag = GrainMeasurement.lagCorrelation(red, width: width, height: height, dx: 1, dy: 0)
        print(String(format: "GRAIN blotches cell 12 px: σ %.3f, lag-1 correlation %.3f", sd, lag))
        #expect(abs(sd - 1) < 0.1)
        #expect(lag > 0.9)
    }

    /// Per pixel at the reference pitch the shares add up (unit variance); at a finer pitch the blotches keep their
    /// amplitude per film area, so their gain falls with the pitch while the fine grain keeps unit variance per pixel.
    @Test func blotchesKeepTheirStrengthPerFilmArea() throws {
        let structure = Self.structure
        let referenceEdge = FilmLook.frameWidthMillimetres * 1000 / structure.referencePitchMicrometres
        func pixelSD(longEdge: Double) throws -> Double {
            let extent = CGRect(x: 0, y: 0, width: longEdge, height: 400)
            let field = Fixtures.linear(
                try EmulsionTestCase.kernels.grainNoise(extent, seed: 5, size: 1, structure: structure)
                    .cropped(to: CGRect(x: 0, y: 0, width: 1024, height: 400)))
            return GrainMeasurement.standardDeviation(field.map(\.y))
        }
        let atReference = try pixelSD(longEdge: referenceEdge.rounded())
        let fineShare = structure.fineShare
        let atTriple = try pixelSD(longEdge: (3 * referenceEdge).rounded())
        let pitchRatio = 1 / 3.0
        let blotchShare = 1 - fineShare
        // At 3× the pixels the fine clump is wider than a quarter pixel, so it keeps the taps' Σw² of its variance.
        let sigma = structure.fineSigmaMicrometres / (structure.referencePitchMicrometres * pitchRatio)
        let radius = Int(Kernels.gaussianRadius(sigma: sigma))
        let taps = (-radius...radius).map { exp(-Double($0 * $0) / (2 * sigma * sigma)) }
        let kept = pow(taps.map { $0 * $0 }.reduce(0, +) / pow(taps.reduce(0, +), 2), 2)
        let expectedTriple = (fineShare * kept + blotchShare * pitchRatio * pitchRatio).squareRoot()
        print(
            String(
                format: "GRAIN structure per-pixel σ: reference %.3f, 3× pixels %.3f (expected ≈ %.3f)", atReference, atTriple,
                expectedTriple))
        #expect(abs(atReference - 1) < 0.05)
        #expect(abs(atTriple - expectedTriple) < 0.04)
    }

    /// The tone weight multiplies σ at its knots, and the kernel table carries exactly those knots.
    @Test func toneWeightScalesTheTable() throws {
        let structure = Self.structure
        let plain = Grain.densitySigma(logExposure: .zero, amount: 1, size: 1, longEdge: 2400)
        let weighted = Grain.densitySigma(logExposure: .zero, amount: 1, size: 1, longEdge: 2400, structure: structure)
        #expect(simd_reduce_max(simd_abs(weighted - plain)) < 1e-12, "factor 1 at mid-gray")
        let shadow = SIMD3<Double>(repeating: -1.27)
        let ratio =
            Grain.densitySigma(logExposure: shadow, amount: 1, size: 1, longEdge: 2400, structure: structure)
            / Grain.densitySigma(logExposure: shadow, amount: 1, size: 1, longEdge: 2400)
        #expect(simd_reduce_max(simd_abs(ratio - 1.4)) < 1e-9)
        let arguments = Grain.kernelArguments(amount: 1, size: 1, color: 1, longEdge: 2400, structure: structure)
        let knots = arguments.prefix(8).compactMap { ($0 as? CIVector)?.w }
        #expect(knots.map(Double.init) == structure.toneLogExposure)
    }

    @Test func stockFilesValidateTheirGrainSection() throws {
        var stock = try FilmStock.bundled(named: "emulsion-default")
        stock.grain = Self.structure
        #expect(try FilmModel(stock: stock).grainStructure == Self.structure)
        let decoded = try FilmStock(data: stock.encoded())
        #expect(decoded.grain == Self.structure)
        var broken = Self.structure
        broken.cellShares = [0.6, 0.5]
        stock.grain = broken
        #expect(throws: EmulsionError.self) { try FilmModel(stock: stock) }
    }
}
