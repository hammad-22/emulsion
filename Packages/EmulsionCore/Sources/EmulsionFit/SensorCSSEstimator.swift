import CryptoKit
import EmulsionCore
import Foundation
import simd

/// Camera spectral sensitivity (CSS) estimator (MOV-207), written from the papers' descriptions with no third-party code or data.
///
/// 1. Diffraction grating: the setup of Makabe et al. (2025, arXiv:2508.00330), with the grating's efficiency solved from
///    the camera's DNG `ColorMatrix` tags instead of a camera subspace.
/// 2. DNG `ColorMatrix` fallback: the idea of Solomatov & Akkaynak (2023, arXiv:2304.11549), solved by ridge regression
///    in a camera subspace rather than their autoencoder.
///
/// Both have only been checked on simulated captures. Absolute exposure is unobservable, so curves are relative.
enum SensorCSSEstimator {
    /// Default number of centered camera subspace components retained by modified Gram–Schmidt.
    static let defaultMaxBasisComponents = 5
    /// Cosine terms in the grating's inverse efficiency 1/η(λ); Makabe et al. (2025) use 7 terms for η.
    static let efficiencyTermCount = 7
    /// Weight on the squared slope of 1/η (k² for the k-th cosine). This and `spectrumSmoothness` come from a sweep over
    /// simulated captures with flat, tilted, blazed and random gratings and up to 3% noise.
    static let efficiencySmoothness = 1e-3
    /// Weight on the squared second difference of a measured curve: calms noise where the lamp is dim.
    static let spectrumSmoothness = 1e-3
    /// Largest share of the `ColorMatrix` signal a grating estimate may leave unexplained: a coarse check, chosen in
    /// simulation. It catches tags that are clearly wrong, but about a quarter of tags from another maker's camera pass, and
    /// a wrong wavelength scale or a blurred slit doesn't show in it (`emulsion-fit sensor --cameras`).
    static let maximumMatrixMisfit = 0.025
    /// Weight pulling a `ColorMatrix` estimate toward the mean camera's shape.
    static let defaultMatrixRegularization = 1e-2
    /// A channel whose curve peaks below this share of the strongest one is treated as dead: noise, not a sensor response.
    static let minimumChannelPeak = 0.05
    /// Norm threshold below which a residual camera vector is treated as linearly dependent in Gram–Schmidt.
    static let orthogonalizationTolerance = 1e-8

    struct Basis: Sendable {
        let grid: SpectralGrid
        /// Mean sensitivity per channel [R, G, B], each of length `grid.count`.
        let mean: [[Double]]
        /// Per-channel orthonormal basis columns: `components[channel][k][lambdaIndex]`.
        let components: [[[Double]]]

        var isValid: Bool {
            let n = grid.count
            guard n > 0, mean.count == 3, components.count == 3 else { return false }
            guard mean.allSatisfy({ $0.count == n && $0.allSatisfy(\.isFinite) }) else { return false }
            return components.allSatisfy { channelComps in
                channelComps.allSatisfy { $0.count == n && $0.allSatisfy(\.isFinite) }
            }
        }
    }

    struct MatrixObservation: Sendable {
        let illuminantKelvin: Double
        /// DNG `ColorMatrix`: CIE XYZ under this illuminant (not adapted to D50) → camera native RGB, at any overall scale.
        /// From a real file, apply `CameraCalibration` and `AnalogBalance` first: they change the channel gains.
        let colorMatrix: simd_double3x3

        /// Row by row.
        var matrixEntries: [Double] { (0..<3).flatMap { r in (0..<3).map { c in colorMatrix[c, r] } } }
        var values: [Double] { [illuminantKelvin] + matrixEntries }
        var isValid: Bool { illuminantKelvin > 0 && values.allSatisfy(\.isFinite) }
    }

    // MARK: - Diffraction grating

    /// Estimates camera CSS from dispersed Bayer RAW spectra, `observed[c][λ] ≈ lampSPD[λ] · η[λ] · S_c[λ]`, where the
    /// grating's smooth efficiency η is unknown.
    ///
    /// Dividing by the lamp gives every curve's shape up to 1/η, which all channels share. A capture alone can't tell η from
    /// unequal channel gains, so 1/η is solved from what the camera's `ColorMatrix` tags say about the same curves:
    /// linear in the weights of 1/η (constant term fixed at 1) and in each matrix's unknown scale.
    ///
    /// Nil when the matrices and the capture disagree by more than `maximumMatrixMisfit`; passing is no proof that they
    /// belong together. Subtract the black level from `observed` first. In simulation, a wavelength scale 1 nm off or a slit
    /// blurring 10 nm costs more accuracy than 1% noise.
    static func estimateFromGrating(
        lampSPD: [Double],
        observed: [[Double]],
        matrices: [MatrixObservation],
        grid: SpectralGrid = .standard,
        cameraModel: String = "unknown",
        provenance: String = "Diffraction grating, efficiency from DNG ColorMatrix"
    ) -> SensorCSSProfile? {
        guard lampSPD.count == grid.count, lampSPD.allSatisfy({ $0 >= 0 && $0.isFinite }),
            let lampPeak = lampSPD.max(), lampPeak > 0,
            observed.count == 3, observed.allSatisfy({ $0.count == grid.count && $0.allSatisfy(\.isFinite) }),
            let observedPeak = observed.joined().max(), observedPeak > 0,
            !matrices.isEmpty, matrices.allSatisfy(\.isValid)
        else { return nil }

        let lamp = lampSPD.map { $0 / lampPeak }
        var dispersed: [[Double]] = []
        for channel in observed {
            guard let curve = smoothQuotient(channel.map { $0 / observedPeak }, by: lamp) else { return nil }
            dispersed.append(curve.map { max(0, $0) })
        }
        guard let dispersedPeak = dispersed.joined().max(), dispersedPeak > 0 else { return nil }
        dispersed = dispersed.map { channel in channel.map { $0 / dispersedPeak } }

        let inverseEfficiency = cosineBasis(grid: grid, count: efficiencyTermCount)
        // One row per matrix, channel and XYZ axis: Σ weight_k · responses[k] = scale_m · targets[m].
        var responses = [[Double]](repeating: [], count: efficiencyTermCount)
        var targets = [[Double]](repeating: [], count: matrices.count)
        for (m, observation) in matrices.enumerated() {
            guard let samples = MatrixSamples(observation: observation, grid: grid) else { return nil }
            for (c, curve) in dispersed.enumerated() {
                for (k, term) in inverseEfficiency.enumerated() {
                    responses[k] += samples.explainable(by: zip(curve, term).map { $0 * $1 })
                }
                for other in matrices.indices {
                    targets[other] += other == m ? samples.target(channel: c) : [0, 0, 0]
                }
            }
        }
        let varying = responses.dropFirst()
        guard
            let solution = solveRidge(
                columns: Array(varying) + targets.map { $0.map(-) }, rhs: responses[0].map(-),
                penalties: varying.indices.map { efficiencySmoothness * pow(Double($0), 2) } + targets.map { _ in 0 })
        else { return nil }
        let weights = [1] + solution.prefix(varying.count)
        let scales = Array(solution.suffix(matrices.count))
        let correction = combination(of: inverseEfficiency, weights: weights)
        guard correction.allSatisfy({ $0 > 0 }), scales.allSatisfy({ $0 > 0 }) else { return nil }

        let expected = combination(of: targets, weights: scales)
        let misfit = zip(combination(of: responses, weights: weights), expected).map { $0 - $1 }
        guard misfit.rms <= maximumMatrixMisfit * expected.rms else { return nil }
        let channelMisfits = (0..<3).map { c in
            misfit.indices.filter { ($0 / 3) % 3 == c }.map { misfit[$0] }.rms / expected.rms
        }

        let curves = dispersed.map { channel in zip(channel, correction).map { $0 * $1 } }
        guard hasThreeLiveChannels(curves), let peak = curves.joined().max(), peak.isFinite else { return nil }
        let normalized = curves.map { channel in channel.map { $0 / peak } }
        return SensorCSSProfile(
            cameraModel: cameraModel,
            method: .diffractionGrating,
            wavelengthsNanometers: grid.wavelengths,
            red: normalized[0],
            green: normalized[1],
            blue: normalized[2],
            channelRMSResiduals: channelMisfits,
            inputSHA256: digest(lampSPD + observed.flatMap { $0 } + matrices.flatMap(\.values)),
            provenance: provenance
        )
    }

    /// What one `ColorMatrix` says about a camera, in the coordinates its own least-squares fit can see: three numbers per
    /// channel. A camera's response outside them is lost in the matrix, so comparing it there would bias the fit.
    private struct MatrixSamples {
        private let lightByPatch: [[Double]]
        /// Orthonormal columns spanning the patches' XYZ, and XYZ in those coordinates: `XYZ = axes · axisXYZ`.
        private let axes: [[Double]]
        private let axisXYZ: [SIMD3<Double>]
        private let rows: [SIMD3<Double>]

        init?(observation: MatrixObservation, grid: SpectralGrid) {
            let light = unitLuminanceIlluminant(grid: grid, kelvin: observation.illuminantKelvin)
            let lightByPatch = UpsamplingComparison.syntheticReflectances(on: grid).map { patch in zip(light, patch).map { $0 * $1 } }
            let observer = grid.wavelengths.map { AnalyticObserver.xyz(nanometers: $0) }
            let xyz = (0..<3).map { axis in lightByPatch.map { $0.dot(observer.map { $0[axis] }) } }
            let axes = orthonormalized(xyz, limit: 3)
            guard axes.count == 3 else { return nil }
            self.lightByPatch = lightByPatch
            self.axes = axes
            axisXYZ = axes.map { axis in SIMD3(axis.dot(xyz[0]), axis.dot(xyz[1]), axis.dot(xyz[2])) }
            let m = observation.colorMatrix
            let largest = observation.matrixEntries.map(abs).max() ?? 0
            guard largest > 0 else { return nil }
            rows = (0..<3).map { r in SIMD3(m[0, r], m[1, r], m[2, r]) / largest }
        }

        func explainable(by curve: [Double]) -> [Double] {
            let responses = lightByPatch.map { $0.dot(curve) }
            return axes.map { $0.dot(responses) }
        }

        func target(channel: Int) -> [Double] { axisXYZ.map { ($0 * rows[channel]).sum() } }
    }

    /// `values / divisor` as the smoothest curve that still reproduces `values`; nil when the divisor is zero almost everywhere.
    private static func smoothQuotient(_ values: [Double], by divisor: [Double]) -> [Double]? {
        let n = values.count
        guard n >= 3 else { return nil }
        var normal = [Double](repeating: 0, count: n * n)
        for i in 0..<n { normal[i * n + i] = divisor[i] * divisor[i] }
        let secondDifference = [1.0, -2.0, 1.0]
        for start in 0..<(n - 2) {
            for i in 0..<3 {
                for j in 0..<3 {
                    normal[(start + i) * n + start + j] += spectrumSmoothness * secondDifference[i] * secondDifference[j]
                }
            }
        }
        return NormalEquations.solve(normal, zip(values, divisor).map { $0 * $1 })
    }

    // MARK: - DNG ColorMatrix fallback

    /// Estimates camera CSS from DNG `ColorMatrix` tags by ridge regression in a camera basis.
    ///
    /// `ColorMatrix` maps XYZ under its own calibration illuminant to camera RGB; adaptation to D50 comes after its
    /// inverse (DNG 1.7.1.0, chapter 6, pp. 101–102): `∫ S_c(λ) E_k(λ) R_j(λ) dλ ≈ t_k · (M_k · XYZ(E_k, R_j))_c`.
    /// The overall scales `t_k` of the matrices are unknown, so those after the first are solved with the curves.
    static func estimateFromColorMatrices(
        observations: [MatrixObservation],
        basis: Basis,
        regularization: Double = defaultMatrixRegularization,
        cameraModel: String = "unknown",
        provenance: String = "Regularized DNG ColorMatrix1/2 fallback solver"
    ) -> SensorCSSProfile? {
        guard basis.isValid,
            !observations.isEmpty,
            observations.allSatisfy(\.isValid),
            regularization >= 0, regularization.isFinite
        else { return nil }

        let grid = basis.grid
        let reflectances = UpsamplingComparison.syntheticReflectances(on: grid)

        struct Sample {
            let observation: Int
            let weightedIlluminant: [Double]
            let cameraRGB: SIMD3<Double>
        }
        var samples: [Sample] = []
        samples.reserveCapacity(observations.count * reflectances.count)
        for (k, obs) in observations.enumerated() {
            let context = SpectralContext(grid: grid, illuminantKelvin: obs.illuminantKelvin)
            let illuminant = unitLuminanceIlluminant(grid: grid, kelvin: obs.illuminantKelvin)
            let cameraWhitePeak = (obs.colorMatrix * context.whitePoint).max()
            guard cameraWhitePeak > 0, cameraWhitePeak.isFinite else { return nil }
            for reflectance in reflectances {
                samples.append(
                    Sample(
                        observation: k,
                        weightedIlluminant: zip(illuminant, reflectance).map { $0 * $1 },
                        cameraRGB: obs.colorMatrix * context.integrate(reflectance: reflectance) / cameraWhitePeak))
            }
        }

        let laterScaleColumns = observations.indices.dropFirst().map { k in
            (0..<3).flatMap { c in samples.map { $0.observation == k ? -$0.cameraRGB[c] : 0 } }
        }
        guard
            let fit = solveJointly(
                basis: basis, response: { curve in samples.map { curve.dot($0.weightedIlluminant) } },
                sharedColumns: laterScaleColumns,
                rhs: (0..<3).flatMap { c in samples.map { $0.observation == 0 ? $0.cameraRGB[c] : 0 } },
                regularization: regularization)
        else { return nil }
        let matrixScales = [1] + fit.sharedWeights
        guard matrixScales.allSatisfy({ $0 > 0 }) else { return nil }
        let estimated = fit.curves
        let residuals = (0..<3).map { c in
            samples.map { matrixScales[$0.observation] * $0.cameraRGB[c] - estimated[c].dot($0.weightedIlluminant) }.rms
        }

        guard let peak = estimated.flatMap({ $0 }).max(), peak > 0, peak.isFinite,
            residuals.allSatisfy(\.isFinite)
        else { return nil }
        let normalized = estimated.map { ch in ch.map { $0 / peak } }

        return SensorCSSProfile(
            cameraModel: cameraModel,
            method: .dngColorMatrix,
            wavelengthsNanometers: grid.wavelengths,
            red: normalized[0],
            green: normalized[1],
            blue: normalized[2],
            channelRMSResiduals: residuals,
            inputSHA256: digest(observations.flatMap(\.values)),
            provenance: provenance
        )
    }

    /// Optimal scale-invariant relative L2 spectral error between estimated and ground-truth 3-channel CSS.
    static func relativeSpectralError(estimated: [[Double]], truth: [[Double]]) -> Double {
        guard estimated.count == truth.count,
            !truth.isEmpty,
            zip(estimated, truth).allSatisfy({ $0.count == $1.count && !$0.isEmpty })
        else { return .nan }
        let estFlat = estimated.flatMap { $0 }
        let trueFlat = truth.flatMap { $0 }
        guard estFlat.allSatisfy(\.isFinite), trueFlat.allSatisfy(\.isFinite) else { return .nan }
        let denom = estFlat.dot(estFlat)
        let truthNorm = sqrt(trueFlat.dot(trueFlat))
        guard denom > 0, truthNorm > 0 else { return .nan }
        let alpha = estFlat.dot(trueFlat) / denom
        let errNorm = sqrt(zip(estFlat, trueFlat).reduce(0.0) { $0 + pow(alpha * $1.0 - $1.1, 2) })
        return errNorm / truthNorm
    }

    /// The self-check's baseline: the average camera's shapes with the best possible gain for each channel. It uses the
    /// true gains, which a solver doesn't have, so losing to it on another camera is not a failure by itself.
    static func averageShapeError(basis: Basis, truth: [[Double]]) -> Double {
        let scaled = zip(basis.mean, truth).map { mean, channel in
            let gain = mean.dot(channel) / mean.dot(mean)
            return mean.map { $0 * gain }
        }
        return relativeSpectralError(estimated: scaled, truth: truth)
    }

    // MARK: - Synthetic helpers

    /// Synthetic 3-channel camera spectral sensitivity (smooth Gaussians) for clean-room solver self-tests.
    static func syntheticCamera(
        grid: SpectralGrid = .standard,
        redCenter: Double,
        greenCenter: Double,
        blueCenter: Double,
        redWidth: Double = 36,
        greenWidth: Double = 42,
        blueWidth: Double = 34
    ) -> [[Double]] {
        let specs = [(redCenter, redWidth, 0.92), (greenCenter, greenWidth, 1.0), (blueCenter, blueWidth, 0.84)]
        return specs.map { center, width, amp in
            grid.wavelengths.map { lambda in
                let d = (lambda - center) / width
                return amp * exp(-0.5 * d * d)
            }
        }
    }

    /// Synthetic white LED + CFL lamp SPD (broad phosphor + narrow emission spikes) for grating simulation.
    static func syntheticWhiteLEDAndCFL(grid: SpectralGrid = .standard) -> [Double] {
        grid.wavelengths.map { lambda in
            let blueLED = 0.95 * exp(-0.5 * pow((lambda - 450) / 14, 2))
            let phosphor = 0.72 * exp(-0.5 * pow((lambda - 575) / 55, 2))
            let cflGreen = 0.65 * exp(-0.5 * pow((lambda - 545) / 6, 2))
            let cflRed = 0.55 * exp(-0.5 * pow((lambda - 612) / 7, 2))
            return 0.08 + blueLED + phosphor + cflGreen + cflRed
        }
    }

    /// Clean synthetic multi-camera training ensemble (varying peaks and widths, no measured curves) for self-checks.
    static func syntheticTrainingEnsemble(grid: SpectralGrid = .standard) -> [[[Double]]] {
        [
            syntheticCamera(grid: grid, redCenter: 598, greenCenter: 530, blueCenter: 452, redWidth: 34, greenWidth: 40, blueWidth: 32),
            syntheticCamera(grid: grid, redCenter: 604, greenCenter: 536, blueCenter: 458, redWidth: 38, greenWidth: 44, blueWidth: 35),
            syntheticCamera(grid: grid, redCenter: 610, greenCenter: 540, blueCenter: 462, redWidth: 36, greenWidth: 41, blueWidth: 33),
            syntheticCamera(grid: grid, redCenter: 602, greenCenter: 532, blueCenter: 450, redWidth: 40, greenWidth: 45, blueWidth: 36),
            syntheticCamera(grid: grid, redCenter: 608, greenCenter: 538, blueCenter: 460, redWidth: 35, greenWidth: 42, blueWidth: 34),
            syntheticCamera(grid: grid, redCenter: 600, greenCenter: 534, blueCenter: 455, redWidth: 37, greenWidth: 43, blueWidth: 31),
        ]
    }

    /// A synthetic camera away from the training ensemble's average, with unequal channel gains like a raw sensor's.
    static func syntheticUnevenCamera(grid: SpectralGrid = .standard) -> [[Double]] {
        let camera = syntheticCamera(
            grid: grid, redCenter: 612, greenCenter: 529, blueCenter: 464, redWidth: 34, greenWidth: 45, blueWidth: 31)
        return zip(camera, [0.5, 1.0, 0.7]).map { channel, gain in channel.map { $0 * gain } }
    }

    /// The `ColorMatrix` a profiler would fit for a synthetic camera: least squares from XYZ under the illuminant to camera RGB.
    static func simulateDNGColorMatrix(
        camera: [[Double]],
        grid: SpectralGrid = .standard,
        illuminantKelvin: Double,
        reflectances: [[Double]]? = nil
    ) -> simd_double3x3? {
        let reflectances = reflectances ?? UpsamplingComparison.syntheticReflectances(on: grid)
        let context = SpectralContext(grid: grid, illuminantKelvin: illuminantKelvin)
        let illuminant = unitLuminanceIlluminant(grid: grid, kelvin: illuminantKelvin)
        let xyz = reflectances.map { context.integrate(reflectance: $0) }
        let columns = [xyz.map(\.x), xyz.map(\.y), xyz.map(\.z)]
        var rows: [SIMD3<Double>] = []
        for channel in camera {
            let sensitivity = zip(channel, illuminant).map { $0 * $1 }
            guard let row = NormalEquations.solveLeastSquares(columns: columns, rhs: reflectances.map { sensitivity.dot($0) })
            else { return nil }
            rows.append(SIMD3(row[0], row[1], row[2]))
        }
        return simd_double3x3(rows: rows)
    }

    /// Builds a camera subspace (mean plus orthonormal departures from it) via modified Gram–Schmidt orthonormalization.
    static func buildBasis(
        grid: SpectralGrid = .standard,
        cameras: [[[Double]]],
        maxComponents: Int = defaultMaxBasisComponents
    ) -> Basis? {
        let n = grid.count
        guard n > 0, !cameras.isEmpty, maxComponents >= 0 else { return nil }
        guard cameras.allSatisfy({ cam in cam.count == 3 && cam.allSatisfy({ $0.count == n && $0.allSatisfy(\.isFinite) }) })
        else { return nil }

        // Exposure is arbitrary, so every camera counts equally: one factor for its three channels.
        let peaks = cameras.map { $0.flatMap { $0 }.max() ?? 0 }
        guard peaks.allSatisfy({ $0 > 0 }) else { return nil }
        let cameras = zip(cameras, peaks).map { camera, peak in camera.map { channel in channel.map { $0 / peak } } }

        let count = Double(cameras.count)
        var means: [[Double]] = []
        var comps: [[[Double]]] = []

        for c in 0..<3 {
            let mean = (0..<n).map { i in cameras.reduce(0.0) { $0 + $1[c][i] } / count }
            means.append(mean)
            comps.append(orthonormalized(cameras.map { cam in (0..<n).map { cam[c][$0] - mean[$0] } }, limit: maxComponents))
        }
        return Basis(grid: grid, mean: means, components: comps)
    }

    /// The first `limit` independent directions of `vectors`, by modified Gram–Schmidt.
    private static func orthonormalized(_ vectors: [[Double]], limit: Int) -> [[Double]] {
        var directions: [[Double]] = []
        for vector in vectors where directions.count < limit {
            var residual = vector
            for direction in directions {
                let projection = residual.dot(direction)
                residual = zip(residual, direction).map { $0 - projection * $1 }
            }
            let norm = residual.norm
            if norm > orthogonalizationTolerance { directions.append(residual.map { $0 / norm }) }
        }
        return directions
    }

    /// Planckian power × Δλ, scaled so a perfect white has Y = 1 (the scale `SpectralContext` integrates with).
    private static func unitLuminanceIlluminant(grid: SpectralGrid, kelvin: Double) -> [Double] {
        let power = grid.wavelengths.map { PlanckianIlluminant.relativePower(nanometers: $0, kelvin: kelvin) }
        let whiteY = zip(grid.wavelengths, power).reduce(0.0) { $0 + AnalyticObserver.xyz(nanometers: $1.0).y * $1.1 }
        return power.map { $0 / whiteY }
    }

    private static func combination(of curves: [[Double]], weights: [Double]) -> [Double] {
        curves[0].indices.map { i in zip(weights, curves).reduce(0.0) { $0 + $1.0 * $1.1[i] } }
    }

    /// Least squares over the stacked rows of all three channels: `S_c = s_c · mean_c + B_c · w_c`, clamped at zero, plus
    /// unknowns every channel shares. `s_c` is not penalized, so the scales stay free. Nil if a channel has no signal.
    private static func solveJointly(
        basis: Basis,
        response: ([Double]) -> [Double],
        sharedColumns: [[Double]],
        rhs: [Double],
        regularization: Double
    ) -> (curves: [[Double]], sharedWeights: [Double])? {
        let channelCurves = zip(basis.mean, basis.components).map { [$0] + $1 }
        let rowsPerChannel = rhs.count / 3
        var columns: [[Double]] = []
        var penalties: [Double] = []
        for (c, curves) in channelCurves.enumerated() {
            for (index, curve) in curves.enumerated() {
                var column = [Double](repeating: 0, count: rhs.count)
                column.replaceSubrange((c * rowsPerChannel)..<((c + 1) * rowsPerChannel), with: response(curve))
                columns.append(column)
                penalties.append(index == 0 ? 0 : regularization)
            }
        }
        columns += sharedColumns
        penalties += sharedColumns.map { _ in 0 }
        guard let solution = solveRidge(columns: columns, rhs: rhs, penalties: penalties) else { return nil }

        var remaining = solution[...]
        var estimated: [[Double]] = []
        for curves in channelCurves {
            let weights = Array(remaining.prefix(curves.count))
            remaining = remaining.dropFirst(curves.count)
            let curve = combination(of: curves, weights: weights).map { max(0, $0) }
            guard weights[0] > 0 else { return nil }
            estimated.append(curve)
        }
        guard hasThreeLiveChannels(estimated) else { return nil }
        return (estimated, Array(remaining))
    }

    private static func hasThreeLiveChannels(_ curves: [[Double]]) -> Bool {
        let peaks = curves.map { $0.max() ?? 0 }
        guard let strongest = peaks.max(), strongest > 0 else { return false }
        return peaks.allSatisfy { $0 >= minimumChannelPeak * strongest }
    }

    /// Ridge-regularized normal equations `(AᵀA + diag(penalties)) x = Aᵀb`.
    private static func solveRidge(columns: [[Double]], rhs: [Double], penalties: [Double]) -> [Double]? {
        let p = columns.count
        var normal = [Double](repeating: 0, count: p * p)
        for i in 0..<p {
            for j in i..<p {
                let value = columns[i].dot(columns[j]) + (i == j ? penalties[i] : 0)
                normal[i * p + j] = value
                normal[j * p + i] = value
            }
        }
        guard let solution = NormalEquations.solve(normal, columns.map { $0.dot(rhs) }), solution.allSatisfy(\.isFinite)
        else { return nil }
        return solution
    }

    /// `cos(kπx)` for x from 0 to 1 across the grid. Unlike a full Fourier series, it doesn't force both ends to match.
    private static func cosineBasis(grid: SpectralGrid, count: Int) -> [[Double]] {
        (0..<count).map { k in grid.normalizedCoordinates.map { cos(Double(k) * .pi * ($0 + 1) / 2) } }
    }

    private static func digest(_ values: [Double]) -> String {
        var bytes = Data(capacity: values.count * MemoryLayout<UInt64>.size)
        for v in values {
            let canonical = v == 0 ? 0.0 : v
            var bits = canonical.bitPattern.littleEndian
            withUnsafeBytes(of: &bits) { bytes.append(contentsOf: $0) }
        }
        return SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }
}
