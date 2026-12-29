import EmulsionCore
import Foundation
import simd

/// Scores both sensor solvers on simulated captures of measured cameras (MOV-207). The camera curves are real; the lamp,
/// gratings, noise and `ColorMatrix` tags are simulated, so this says nothing yet about a real capture.
struct SensorCSSValidation {
    struct Score {
        /// Relative spectral errors of the captures that were solved, ascending.
        let errors: [Double]
        let rejected: Int
        /// The largest share of the `ColorMatrix` signal left unexplained in a solved capture.
        let largestMisfit: Double

        var median: Double { quantile(0.5) }
        var ninetiethPercentile: Double { quantile(0.9) }
        var attempts: Int { errors.count + rejected }

        /// Nearest rank; NaN when nothing was solved.
        private func quantile(_ q: Double) -> Double {
            guard !errors.isEmpty else { return .nan }
            return errors[Int((q * Double(errors.count - 1)).rounded())]
        }
    }

    /// One way of taking the capture. The solver is always told the true lamp, and never told about the other faults.
    struct Setup {
        let name: String
        let lamp: [Double]
        let efficiencies: [[Double]]
        var noise = false
        /// Error in the capture's wavelength scale.
        var shiftNanometers = 0.0
        /// The slit's line spread, full width at half maximum.
        var blurNanometers = 0.0
    }

    static let shotNoise = 0.01
    /// Read noise as a share of the brightest reading.
    static let readNoise = 0.001
    private static let noiseSeed: UInt64 = 207

    let cameraCount: Int
    let grating: [(setup: Setup, score: Score)]
    /// Captures paired with another maker's tags: every one that isn't rejected is a wrong result.
    let foreignTags: Score
    /// `ColorMatrix` alone, over a basis built from the other makers' cameras.
    let matrixOnly: Score

    init(cameras: [MeasuredCamera], grid: SpectralGrid = .standard) throws(FitError) {
        guard Set(cameras.map(\.maker)).count >= 2 else {
            throw .solverFailed("Sensor validation needs measured cameras from at least two makers.")
        }
        let tags = cameras.map { Self.matrices(of: $0, grid: grid) }
        var random = SplitMix64(seed: Self.noiseSeed)
        cameraCount = cameras.count
        grating = Self.setups(grid: grid).map { setup in
            let results = zip(cameras, tags).flatMap { camera, matrices in
                setup.efficiencies.map { efficiency in
                    let capture = Self.capture(of: camera, setup: setup, efficiency: efficiency, grid: grid, using: &random)
                    return Self.result(
                        SensorCSSEstimator.estimateFromGrating(
                            lampSPD: setup.lamp, observed: capture, matrices: matrices, grid: grid), truth: camera)
                }
            }
            return (setup, Score(results))
        }

        let ideal = Setup(name: "", lamp: SensorCSSEstimator.syntheticWhiteLEDAndCFL(grid: grid), efficiencies: [])
        let flat = grid.wavelengths.map { _ in 1.0 }
        foreignTags = Score(
            cameras.flatMap { camera in
                let capture = Self.capture(of: camera, setup: ideal, efficiency: flat, grid: grid, using: &random)
                return zip(cameras, tags).filter { $0.0.maker != camera.maker }.map { _, matrices in
                    Self.result(
                        SensorCSSEstimator.estimateFromGrating(
                            lampSPD: ideal.lamp, observed: capture, matrices: matrices, grid: grid), truth: camera)
                }
            })
        matrixOnly = Score(
            zip(cameras, tags).map { camera, matrices in
                let others = cameras.filter { $0.maker != camera.maker }.map(\.curves)
                return Self.result(
                    SensorCSSEstimator.buildBasis(grid: grid, cameras: others).flatMap {
                        SensorCSSEstimator.estimateFromColorMatrices(observations: matrices, basis: $0)
                    }, truth: camera)
            })
    }

    func markdown() -> String {
        func row(_ name: String, _ score: Score) -> String {
            let percentages = [score.median, score.ninetiethPercentile, score.errors.last ?? .nan, score.largestMisfit]
                .map { String(format: "%.2f%%", $0 * 100) }
            return "| \(name) | " + percentages.joined(separator: " | ") + " | \(score.rejected) of \(score.attempts) |\n"
        }
        return """
            ## Simulated captures of \(cameraCount) measured cameras

            Real camera curves; simulated lamp, gratings, noise and ColorMatrix tags. Unless a row says otherwise, the lamp \
            spectrum and wavelength scale are perfectly known and the slit is perfectly sharp.

            | Capture | Median error | 90th percentile | Largest | Largest misfit | Rejected |
            |---|---|---|---|---|---|

            """ + grating.map { row("Grating: " + $0.setup.name, $0.score) }.joined()
                + row("Grating: another maker's ColorMatrix (should all be rejected)", foreignTags)
                + row("ColorMatrix alone, other makers' basis", matrixOnly)
    }

    /// The first two rows use the kinds of grating the solver's weights were chosen on; the rest are outside that sweep.
    private static func setups(grid: SpectralGrid) -> [Setup] {
        let lamp = SensorCSSEstimator.syntheticWhiteLEDAndCFL(grid: grid)
        let usual = gratingEfficiencies(grid: grid)
        let redBlaze = grid.normalizedCoordinates.map { exp(-0.5 * pow(($0 - 0.3) / 0.6, 2)) }
        return [
            Setup(name: "ideal", lamp: lamp, efficiencies: usual),
            Setup(name: "1% noise", lamp: lamp, efficiencies: usual, noise: true),
            Setup(name: "1% noise, steep red blaze", lamp: lamp, efficiencies: [redBlaze], noise: true),
            Setup(name: "1% noise, spiky fluorescent lamp", lamp: fluorescentLamp(grid: grid), efficiencies: usual, noise: true),
            Setup(name: "wavelengths off by 1 nm", lamp: lamp, efficiencies: usual, shiftNanometers: 1),
            Setup(name: "wavelengths off by 2 nm", lamp: lamp, efficiencies: usual, shiftNanometers: 2),
            Setup(name: "10 nm slit blur", lamp: lamp, efficiencies: usual, blurNanometers: 10),
        ]
    }

    /// Narrow lines on a dim continuum, invented rather than measured.
    private static func fluorescentLamp(grid: SpectralGrid) -> [Double] {
        let lines: [(center: Double, height: Double)] = [(436, 0.6), (488, 0.3), (545, 1), (587, 0.4), (611, 0.9)]
        return grid.wavelengths.map { lambda in
            lines.reduce(0.06) { $0 + $1.height * exp(-0.5 * pow((lambda - $1.center) / 6, 2)) }
        }
    }

    private static func capture(
        of camera: MeasuredCamera, setup: Setup, efficiency: [Double], grid: SpectralGrid, using random: inout SplitMix64
    ) -> [[Double]] {
        let exact = camera.curves.map { curve in zip(zip(setup.lamp, efficiency), curve).map { $0.0 * $0.1 * $1 } }
        let optical = exact.map {
            shifted(blurred($0, by: setup.blurNanometers, grid: grid), by: setup.shiftNanometers, grid: grid)
        }
        return setup.noise ? addingNoise(to: optical, using: &random) : optical
    }

    private static func blurred(_ spectrum: [Double], by fullWidth: Double, grid: SpectralGrid) -> [Double] {
        guard fullWidth > 0 else { return spectrum }
        let deviation = fullWidth / (8 * log(2)).squareRoot()
        return grid.wavelengths.map { center in
            let weights = grid.wavelengths.map { exp(-0.5 * pow(($0 - center) / deviation, 2)) }
            return weights.dot(spectrum) / weights.reduce(0, +)
        }
    }

    private static func shifted(_ spectrum: [Double], by nanometers: Double, grid: SpectralGrid) -> [Double] {
        let fraction = nanometers / grid.stepNanometers
        return spectrum.indices.map { i in
            spectrum[i] + fraction * (spectrum[min(i + 1, spectrum.count - 1)] - spectrum[i])
        }
    }

    private static func result(_ profile: SensorCSSProfile?, truth: MeasuredCamera) -> (error: Double, misfit: Double)? {
        profile.map {
            (
                SensorCSSEstimator.relativeSpectralError(estimated: [$0.red, $0.green, $0.blue], truth: truth.curves),
                $0.channelRMSResiduals.rms
            )
        }
    }

    /// `ColorMatrix` tags fitted on other patches than the solver assumes, as a real profiler's would be.
    private static func matrices(of camera: MeasuredCamera, grid: SpectralGrid) -> [SensorCSSEstimator.MatrixObservation] {
        let patches = profilingPatches(grid: grid)
        return [PlanckianIlluminant.cieAKelvin, PlanckianIlluminant.daylightCCT].compactMap { kelvin in
            SensorCSSEstimator.simulateDNGColorMatrix(camera: camera.curves, grid: grid, illuminantKelvin: kelvin, reflectances: patches)
                .map { SensorCSSEstimator.MatrixObservation(illuminantKelvin: kelvin, colorMatrix: $0) }
        }
    }

    /// Bumps across the visible range, narrow and wide, plus a gray: invented, like every curve here.
    private static func profilingPatches(grid: SpectralGrid) -> [[Double]] {
        let bumps = stride(from: 410.0, through: 680, by: 30).flatMap { center in
            [28.0, 65].map { width in
                grid.wavelengths.map { lambda in 0.05 + 0.6 * exp(-0.5 * pow((lambda - center) / width, 2)) }
            }
        }
        return bumps + [grid.wavelengths.map { _ in 0.5 }]
    }

    /// Flat, tilted, blazed and wavy: the kinds the solver's weights were chosen on.
    static func gratingEfficiencies(grid: SpectralGrid) -> [[Double]] {
        let shapes: [(Double) -> Double] = [
            { _ in 1 },
            { u in 0.6 + 0.35 * u },
            { u in exp(-0.5 * pow((u + 0.3) / 0.7, 2)) },
            { u in
                let slow = 0.18 * cos(.pi * u) + 0.09 * sin(2 * .pi * u)
                return 0.85 + slow - 0.05 * cos(2 * .pi * u)
            },
        ]
        return shapes.map { grid.normalizedCoordinates.map($0) }
    }

    private static func addingNoise(to capture: [[Double]], using random: inout SplitMix64) -> [[Double]] {
        let peak = capture.joined().max() ?? 0
        return capture.map { channel in
            channel.map { $0 * (1 + shotNoise * gaussian(using: &random)) + readNoise * peak * gaussian(using: &random) }
        }
    }

    /// Box–Muller.
    private static func gaussian(using random: inout SplitMix64) -> Double {
        let radius = (-2 * log(1 - Double.random(in: 0..<1, using: &random))).squareRoot()
        return radius * cos(2 * .pi * Double.random(in: 0..<1, using: &random))
    }
}

extension SensorCSSValidation.Score {
    fileprivate init(_ results: [(error: Double, misfit: Double)?]) {
        let solved = results.compactMap { $0 }
        errors = solved.map(\.error).sorted()
        rejected = results.count - solved.count
        largestMisfit = solved.map(\.misfit).max() ?? .nan
    }
}
