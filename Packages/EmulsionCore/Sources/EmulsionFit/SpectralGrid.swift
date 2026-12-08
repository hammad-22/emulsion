/// Uniform wavelength grid for spectral upsampling.
struct SpectralGrid: Sendable {
    /// 380–780 nm at 5 nm: 81 samples.
    static let standard = SpectralGrid(startNanometers: 380, endNanometers: 780, stepNanometers: 5)

    let startNanometers: Double
    let endNanometers: Double
    let stepNanometers: Double
    let wavelengths: [Double]

    init(startNanometers: Double, endNanometers: Double, stepNanometers: Double) {
        self.startNanometers = startNanometers
        self.endNanometers = endNanometers
        self.stepNanometers = stepNanometers
        let count = Int(((endNanometers - startNanometers) / stepNanometers).rounded()) + 1
        wavelengths = (0..<count).map { startNanometers + Double($0) * stepNanometers }
    }

    var count: Int { wavelengths.count }

    /// Each wavelength mapped linearly onto [-1, 1].
    var normalizedCoordinates: [Double] {
        wavelengths.map { 2 * ($0 - startNanometers) / (endNanometers - startNanometers) - 1 }
    }
}
