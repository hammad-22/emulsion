/// A slide seen by one light through 16 wavelengths, checked against 5 nm (docs/CONSTANTS.md, "SlideViewing").
struct SlideViewing: Codable, Sendable, Equatable {
    /// Assumed: a blackbody stands in for each light.
    enum Light: String, CaseIterable, Codable, Sendable {
        case lightTable, tungstenProjector, xenonProjector

        var kelvin: Double {
            switch self {
            case .lightTable: 5000
            case .tungstenProjector: PlanckianIlluminant.studioTungstenCCT
            case .xenonProjector: 5400
            }
        }
    }

    /// The engine's bins (MOV-221): 400–700 nm at 20 nm.
    static let bins = SpectralGrid(startNanometers: 400, endNanometers: 700, stepNanometers: 20)

    let light: Light
    let kelvin: Double
    /// Per bin: X, Y, Z of the light alone, summing to Y = 1.
    let weights: [[Double]]
    /// CIE 1976 color difference from the 5 nm sum, over a lattice of dye amounts.
    let rmsDeltaE76: Double
    let maxDeltaE76: Double

    static func comparing(_ dyeSet: NegativeDyeSet, over amounts: [[Double]]) -> [SlideViewing] {
        Light.allCases.map { light in
            let differences = deltaE76(
                colors(dyeSet, amounts, on: .standard, light: light), colors(dyeSet, amounts, on: bins, light: light))
            return SlideViewing(
                light: light, kelvin: light.kelvin,
                weights: SpectralContext(grid: bins, illuminantKelvin: light.kelvin).weights.map { [$0.x, $0.y, $0.z] },
                rmsDeltaE76: differences.rms, maxDeltaE76: differences.maxAbs)
        }
    }

    /// CIE L*a*b* of each set of dye amounts, relative to the bare light.
    static func colors(_ dyeSet: NegativeDyeSet, _ amounts: [[Double]], on grid: SpectralGrid, light: Light) -> [SIMD3<Double>] {
        let sampled = dyeSet.resampled(onto: grid.wavelengths)
        let context = SpectralContext(grid: grid, illuminantKelvin: light.kelvin)
        return amounts.map {
            context.cieLab(fromXYZ: context.integrate(reflectance: SpectralResponsivities.transmittance(sampled.spectralDensity($0))))
        }
    }

    static func deltaE76(_ expected: [SIMD3<Double>], _ colors: [SIMD3<Double>]) -> [Double] {
        zip(expected, colors).map { expected, color in
            let difference = expected - color
            return (difference * difference).sum().squareRoot()
        }
    }
}
