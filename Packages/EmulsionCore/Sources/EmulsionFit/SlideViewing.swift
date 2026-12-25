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
        let reference = SpectralGrid.standard
        func transmittances(_ grid: SpectralGrid) -> [[Double]] {
            let sampled = dyeSet.resampled(onto: grid.wavelengths)
            return amounts.map { SpectralResponsivities.transmittance(sampled.spectralDensity($0)) }
        }
        let (fine, coarse) = (transmittances(reference), transmittances(bins))
        return Light.allCases.map { light in
            let fineContext = SpectralContext(grid: reference, illuminantKelvin: light.kelvin)
            let binContext = SpectralContext(grid: bins, illuminantKelvin: light.kelvin)
            let differences = zip(fine, coarse).map { fine, coarse in
                let expected = fineContext.cieLab(fromXYZ: fineContext.integrate(reflectance: fine))
                let binned = binContext.cieLab(fromXYZ: binContext.integrate(reflectance: coarse))
                let difference = expected - binned
                return (difference * difference).sum().squareRoot()
            }
            return SlideViewing(
                light: light, kelvin: light.kelvin, weights: binContext.weights.map { [$0.x, $0.y, $0.z] }, rmsDeltaE76: differences.rms,
                maxDeltaE76: differences.maxAbs)
        }
    }
}
