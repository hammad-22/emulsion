import EmulsionCore
import Foundation
import simd

/// Scores both sensor solvers on simulated captures of measured cameras (MOV-207). The camera curves are real; the lamp,
/// gratings, noise and `ColorMatrix` tags are simulated, so this says nothing yet about a real capture.
struct SensorCSSValidation {
    struct Score: Equatable {
        /// Relative spectral errors of the captures that were solved, ascending.
        let errors: [Double]
        let rejected: Int

        var median: Double { quantile(0.5) }
        var ninetiethPercentile: Double { quantile(0.9) }

        /// Nearest rank; NaN when nothing was solved.
        private func quantile(_ q: Double) -> Double {
            guard !errors.isEmpty else { return .nan }
            return errors[Int((q * Double(errors.count - 1)).rounded())]
        }
    }

    static let shotNoise = 0.01
    /// Read noise as a share of the brightest reading.
    static let readNoise = 0.001
    private static let noiseSeed: UInt64 = 207

    let cameraCount: Int
    let gratingClean: Score
    let gratingNoisy: Score
    /// `ColorMatrix` alone, over a basis built from the other makers' cameras.
    let matrixOnly: Score

    init(cameras: [MeasuredCamera], grid: SpectralGrid = .standard) throws(FitError) {
        guard Set(cameras.map(\.maker)).count >= 2 else {
            throw .solverFailed("Sensor validation needs measured cameras from at least two makers.")
        }
        let lamp = SensorCSSEstimator.syntheticWhiteLEDAndCFL(grid: grid)
        var random = SplitMix64(seed: Self.noiseSeed)
        var clean: [Double?] = []
        var noisy: [Double?] = []
        var fallback: [Double?] = []
        for camera in cameras {
            let matrices = Self.matrices(of: camera, grid: grid)
            let error = { (profile: SensorCSSProfile?) in
                profile.map {
                    SensorCSSEstimator.relativeSpectralError(estimated: [$0.red, $0.green, $0.blue], truth: camera.curves)
                }
            }
            for efficiency in Self.gratingEfficiencies(grid: grid) {
                let capture = camera.curves.map { curve in zip(zip(lamp, efficiency), curve).map { $0.0 * $0.1 * $1 } }
                clean.append(
                    error(SensorCSSEstimator.estimateFromGrating(lampSPD: lamp, observed: capture, matrices: matrices, grid: grid)))
                let readings = Self.addingNoise(to: capture, using: &random)
                noisy.append(
                    error(SensorCSSEstimator.estimateFromGrating(lampSPD: lamp, observed: readings, matrices: matrices, grid: grid)))
            }
            let others = cameras.filter { $0.maker != camera.maker }.map(\.curves)
            fallback.append(
                SensorCSSEstimator.buildBasis(grid: grid, cameras: others).flatMap {
                    error(SensorCSSEstimator.estimateFromColorMatrices(observations: matrices, basis: $0))
                })
        }
        cameraCount = cameras.count
        gratingClean = Score(clean)
        gratingNoisy = Score(noisy)
        matrixOnly = Score(fallback)
    }

    func markdown() -> String {
        let rows = [
            ("Grating + ColorMatrix, no noise", gratingClean),
            ("Grating + ColorMatrix, 1% noise", gratingNoisy),
            ("ColorMatrix alone, other makers' basis", matrixOnly),
        ].map { name, score in
            String(
                format: "| %@ | %.2f%% | %.2f%% | %.2f%% | %d of %d |\n", name, score.median * 100, score.ninetiethPercentile * 100,
                (score.errors.last ?? .nan) * 100, score.rejected, score.rejected + score.errors.count)
        }
        return "## Simulated captures of \(cameraCount) measured cameras\n\n"
            + "Real camera curves; simulated lamp, gratings, noise and ColorMatrix tags.\n\n"
            + "| Solver | Median error | 90th percentile | Largest | Rejected |\n|---|---|---|---|---|\n" + rows.joined()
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

    /// Flat, tilted, blazed and wavy.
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
    fileprivate init(_ results: [Double?]) {
        errors = results.compactMap { $0 }.sorted()
        rejected = results.count - errors.count
    }
}
