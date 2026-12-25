import Foundation
import Testing

@testable import EmulsionCore
@testable import EmulsionFit

/// Expected values recomputed independently (SciPy adaptive quadrature and exponential integral) unless a source is named.
struct PaperReflectionTests {
    static let published = PaperReflection(refractiveIndex: 1.5, surfaceReflectance: 0.001)
    static let base = 0.9

    @Test func undyedInternalReflectanceMatchesJudd() {
        // Sourced: Judd 1942 (NBS RP1504), 0.596 at n = 1.50.
        #expect(abs(Self.published.internalReflectance(transmittance: 1) - 0.596) < 0.0006)
    }

    @Test(arguments: [(0.5, 0.050375), (0.8, 0.246712), (0.95, 0.485029), (1.0, 0.613894)])
    func internalReflectanceOfGelatin(_ transmittance: Double, _ expected: Double) {
        #expect(abs(PaperReflection().internalReflectance(transmittance: transmittance) - expected) < 1e-6)
    }

    @Test(arguments: [(1.0, 0.529507), (2.0, 0.176282), (2.5, 0.090426)])
    func reflectionDensityInvertsToTransmittance(_ density: Double, _ transmittance: Double) throws {
        let singlePass = try Self.published.singlePassDensity(forDensity: density, baseReflectance: Self.base)
        #expect(abs(pow(10, -singlePass) - transmittance) < 1e-6)
    }

    @Test(arguments: [(1.5, 0.5, 1.06147), (1.53, 0.5, 1.07929), (1.5, 0.1, 2.57178), (1.53, 0.1, 2.58642)])
    func densityWithoutGlare(_ index: Double, _ transmittance: Double, _ expected: Double) {
        let reflection = PaperReflection(refractiveIndex: index, surfaceReflectance: 0)
        #expect(abs(reflection.density(singlePassDensity: -log10(transmittance), baseReflectance: Self.base) - expected) < 1e-5)
    }

    @Test(arguments: [0.75, 0.9, 1.0], [0.0, 0.001, 0.0022])
    func inverseUndoesForward(_ base: Double, _ surface: Double) throws {
        let reflection = PaperReflection(surfaceReflectance: surface)
        for singlePass in stride(from: -0.05, through: 1.25, by: 0.05) {
            let density = reflection.density(singlePassDensity: singlePass, baseReflectance: base)
            #expect(abs(try reflection.singlePassDensity(forDensity: density, baseReflectance: base) - singlePass) < 1e-9)
        }
    }

    @Test(arguments: [-0.1, 0.02, 0.3, 1.2])
    func slopeMatchesFiniteDifferences(_ singlePass: Double) {
        let reflection = PaperReflection()
        let step = 1e-6
        func reflectance(_ density: Double) -> Double {
            reflection.response(singlePassDensity: density, baseReflectance: Self.base).reflectance
        }
        let slope = reflection.response(singlePassDensity: singlePass, baseReflectance: Self.base).slope
        #expect(abs(slope - (reflectance(singlePass + step) - reflectance(singlePass - step)) / (2 * step)) < 1e-7)
    }

    @Test func densityBeyondTheSurfaceGlareThrows() {
        #expect(throws: PaperPrintError.densityOutOfReach(3.1, surfaceReflectance: 0.001)) {
            try PaperReflection().singlePassDensity(forDensity: 3.1, baseReflectance: Self.base)
        }
    }

    @Test func baseReflectanceShowsItsMinimumDensity() throws {
        let reflection = PaperReflection()
        let base = try reflection.baseReflectance(forMinimumDensity: 0.09)
        #expect(abs(reflection.density(singlePassDensity: 0, baseReflectance: base) - 0.09) < 1e-12)
        #expect(throws: PaperPrintError.self) { try reflection.baseReflectance(forMinimumDensity: -0.1) }
        #expect(throws: PaperPrintError.self) { try reflection.baseReflectance(forMinimumDensity: 3.5) }
    }

    /// Linear interpolation in u = 1 − √(1 − t), as the engine stage will read it.
    @Test(arguments: [1.5, 1.53])
    func engineTableStaysWithinItsStatedError(_ index: Double) {
        let reflection = PaperReflection(refractiveIndex: index)
        let table = reflection.internalReflectanceTable()
        #expect(table.count == 65 && table.first == 0)
        for transmittance in stride(from: 0.005, through: 1, by: 0.0025) {
            let position = (1 - (1 - transmittance).squareRoot()) * Double(table.count - 1)
            let index = min(Int(position), table.count - 2)
            let internalReflectance = table[index] + (position - Double(index)) * (table[index + 1] - table[index])
            let reflectance =
                reflection.surfaceReflectance + reflection.directTransmission * Self.base * pow(transmittance, reflection.directPath)
                / (1 - Self.base * internalReflectance)
            let exact = reflection.density(singlePassDensity: -log10(transmittance), baseReflectance: Self.base)
            #expect(abs(-log10(reflectance) - exact) < 0.0002)
        }
    }

    @Test func engineCarriesTheseConstants() {
        let reflection = PaperReflection()
        #expect(abs(PaperOptics.pathExponent - reflection.directPath) < 1e-8)
        #expect(abs(PaperOptics.directTransmission - reflection.directTransmission) < 1e-9)
        let table = reflection.internalReflectanceTable()
        #expect(PaperOptics.internalReflectanceTable.count == table.count)
        for (engine, exact) in zip(PaperOptics.internalReflectanceTable, table) { #expect(abs(engine - exact) < 1e-9) }
    }

    @Test(arguments: [0.001, 0.0022])
    func engineReflectanceFollowsTheExactEquation(_ surface: Double) {
        let exact = PaperReflection(surfaceReflectance: surface)
        for singlePass in stride(from: 0, through: 2.3, by: 0.01) {
            let engine = PaperOptics.reflectance(
                singlePassDensity: singlePass, baseReflectance: Self.base, surfaceReflectance: surface)
            #expect(abs(-log10(engine) - exact.density(singlePassDensity: singlePass, baseReflectance: Self.base)) < 0.0002)
        }
    }

    @Test func quadratureIntegratesPolynomialsExactly() {
        let rule = GaussLegendre.rule(count: 5)
        for power in 0...9 {
            let integral = zip(rule.nodes, rule.weights).reduce(0) { $0 + $1.1 * pow($1.0, Double(power)) }
            #expect(abs(integral - 1 / Double(power + 1)) < 1e-14)
        }
    }
}
