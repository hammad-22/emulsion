import EmulsionCore

/// Uniform wavelength grid for spectral upsampling.
struct SpectralGrid: Sendable {
    /// 380–780 nm at 5 nm: 81 samples.
    static let standard = SpectralGrid(startNanometers: 380, endNanometers: 780, stepNanometers: 5)

    let startNanometers: Double
    let endNanometers: Double
    let stepNanometers: Double
    let wavelengths: [Double]

    init(startNanometers: Double, endNanometers: Double, stepNanometers: Double) {
        precondition(stepNanometers > 0 && stepNanometers.isFinite, "stepNanometers must be positive and finite")
        precondition(endNanometers > startNanometers, "endNanometers must exceed startNanometers")
        self.startNanometers = startNanometers
        self.endNanometers = endNanometers
        self.stepNanometers = stepNanometers
        let count = Int(((endNanometers - startNanometers) / stepNanometers).rounded()) + 1
        wavelengths = (0..<count).map { startNanometers + Double($0) * stepNanometers }
    }

    var count: Int { wavelengths.count }

    /// Each wavelength mapped linearly onto [-1, 1].
    var normalizedCoordinates: [Double] {
        let span = endNanometers - startNanometers
        return wavelengths.map { 2 * ($0 - startNanometers) / span - 1 }
    }
}

extension PlanckianIlluminant {
    static func spectrum(on grid: SpectralGrid, kelvin: Double) -> [Double] {
        grid.wavelengths.map { relativePower(nanometers: $0, kelvin: kelvin) }
    }
}
