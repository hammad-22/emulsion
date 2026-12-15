import CryptoKit
import Foundation
import simd

/// Clean-room camera spectral sensitivity (CSS) estimator in `EmulsionFit` (MOV-207).
///
/// Implements:
/// 1. Makabe et al. (2025) diffraction-grating joint sensor subspace + Fourier grating-efficiency (`b_η = 7`) solver.
/// 2. Solomatov & Akkaynak (2023) regularized DNG `ColorMatrix1/2` (D50 PCS) fallback solver over a clean camera basis.
enum SensorCSSEstimator {
    /// Default number of centered camera subspace components retained by modified Gram–Schmidt.
    static let defaultMaxBasisComponents = 5
    /// Default Fourier basis count for smooth grating diffraction efficiency η(λ) (Makabe et al. 2025).
    static let defaultEfficiencyBasisCount = 7
    /// Alternating least-squares iteration count for grating joint estimation.
    static let defaultGratingIterations = 30
    /// Ridge regularization for normalized grating ALS normal equations.
    static let defaultGratingRegularization = 1e-6
    /// Ridge regularization for DNG ColorMatrix linear inversion.
    static let defaultMatrixRegularization = 1e-3
    /// Positivity floor applied to unit-mean grating efficiency η(λ) to prevent division/collapse.
    static let efficiencyFloor = 1e-3
    /// Norm threshold below which a residual camera vector is treated as linearly dependent in Gram–Schmidt.
    static let orthogonalizationTolerance = 1e-8

    /// ICC / Adobe DNG 1.7.1.0 Section 6 Profile Connection Space (D50) white point (Y = 1).
    static let d50PCSWhitePoint = SIMD3<Double>(0.96422, 1.0, 0.82521)

    /// Bradford cone response matrix from CIE XYZ (Lam 1985; Adobe DNG 1.7.1.0 Section 6).
    private static let bradfordConeFromXYZ = simd_double3x3(rows: [
        SIMD3(0.8951, 0.2664, -0.1614),
        SIMD3(-0.7502, 1.7135, 0.0367),
        SIMD3(0.0389, -0.0685, 1.0296),
    ])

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
        /// DNG `ColorMatrix` (D50-adapted CIE XYZ PCS → Camera native RGB, 3×3).
        let colorMatrix: simd_double3x3
    }

    // MARK: - Method 1: Makabe 2025 diffraction grating solver

    /// Jointly estimates 3-channel camera CSS in a clean camera subspace (`basis`, Makabe et al. 2025) and unknown
    /// smooth Fourier grating efficiency η(λ) from dispersed Bayer RAW spectra
    /// `observed[channel][lambdaIndex] ≈ lampSPD[lambda] * η[lambda] * S_channel[lambda]`.
    ///
    /// Both `lampSPD` and `observed` are peak-normalized before ALS, and `η(λ)` is renormalized to unit mean
    /// every iteration so the solver and reported `channelRMSResiduals` are invariant to global exposure scale.
    static func estimateFromGrating(
        lampSPD: [Double],
        observed: [[Double]],
        basis: Basis,
        efficiencyBasisCount: Int = defaultEfficiencyBasisCount,
        iterations: Int = defaultGratingIterations,
        regularization: Double = defaultGratingRegularization,
        cameraModel: String = "unknown",
        provenance: String = "Makabe (2025) clean-room grating solver"
    ) -> SensorCSSProfile? {
        let grid = basis.grid
        let n = grid.count
        guard basis.isValid,
            efficiencyBasisCount >= 1,
            iterations >= 1,
            regularization >= 0, regularization.isFinite,
            lampSPD.count == n, lampSPD.allSatisfy(\.isFinite),
            observed.count == 3,
            observed.allSatisfy({ $0.count == n && $0.allSatisfy(\.isFinite) })
        else { return nil }

        guard let lampPeak = lampSPD.max(), lampPeak > 0,
            let obsPeak = observed.flatMap({ $0 }).max(), obsPeak > 0
        else { return nil }

        let lampNorm = lampSPD.map { $0 / lampPeak }
        let obsNorm = observed.map { ch in ch.map { $0 / obsPeak } }
        let etaBasis = fourierBasis(grid: grid, count: efficiencyBasisCount)

        var eta = [Double](repeating: 1.0, count: n)
        var css = basis.mean

        for _ in 0..<iterations {
            // Step 1: hold CSS fixed (starting from the camera subspace mean), solve Fourier grating efficiency η(λ).
            var etaColumns = [[Double]](repeating: [], count: etaBasis.count)
            var etaRHS: [Double] = []
            etaRHS.reserveCapacity(3 * n)
            for c in 0..<3 {
                etaRHS.append(contentsOf: obsNorm[c])
                for k in 0..<etaBasis.count {
                    etaColumns[k].append(contentsOf: (0..<n).map { i in lampNorm[i] * css[c][i] * etaBasis[k][i] })
                }
            }
            guard let a = solveRidge(columns: etaColumns, rhs: etaRHS, lambda: regularization) else { return nil }
            let rawEta = (0..<n).map { i in
                max(efficiencyFloor, zip(a, etaBasis).reduce(0.0) { $0 + $1.0 * $1.1[i] })
            }
            let etaMean = rawEta.reduce(0.0, +) / Double(n)
            guard etaMean > 0, etaMean.isFinite else { return nil }
            eta = rawEta.map { $0 / etaMean }

            // Step 2: hold unit-mean η fixed, solve each channel's weights in the camera subspace S_c = mean_c + B_c·w_c.
            for c in 0..<3 {
                let comps = basis.components[c]
                let meanCurve = basis.mean[c]
                if comps.isEmpty {
                    css[c] = meanCurve
                    continue
                }
                let columns = comps.map { b in
                    (0..<n).map { i in lampNorm[i] * eta[i] * b[i] }
                }
                let rhs = (0..<n).map { i in obsNorm[c][i] - lampNorm[i] * eta[i] * meanCurve[i] }
                guard let w = solveRidge(columns: columns, rhs: rhs, lambda: regularization) else { return nil }
                css[c] = (0..<n).map { i in
                    max(0.0, meanCurve[i] + zip(w, comps).reduce(0.0) { $0 + $1.0 * $1.1[i] })
                }
            }
        }

        // Re-solve global scalar scale for eta against final clamped CSS so residuals reflect the best scale match.
        var num = 0.0
        var den = 0.0
        for c in 0..<3 {
            for i in 0..<n {
                let pred = lampNorm[i] * eta[i] * css[c][i]
                num += pred * obsNorm[c][i]
                den += pred * pred
            }
        }
        let scale = den > 0 ? num / den : 1.0
        guard let peak = css.flatMap({ $0 }).max(), peak > 0, peak.isFinite else { return nil }
        let normalizedCSS = css.map { ch in ch.map { $0 / peak } }
        let residuals = (0..<3).map { c -> Double in
            let diffs = (0..<n).map { i in obsNorm[c][i] - scale * lampNorm[i] * eta[i] * css[c][i] }
            return diffs.rms
        }
        guard residuals.allSatisfy(\.isFinite) else { return nil }

        return SensorCSSProfile(
            cameraModel: cameraModel,
            method: .makabeGrating2025,
            wavelengthsNanometers: grid.wavelengths,
            red: normalizedCSS[0],
            green: normalizedCSS[1],
            blue: normalizedCSS[2],
            channelRMSResiduals: residuals,
            inputSHA256: digest(lampSPD + observed.flatMap { $0 }),
            provenance: provenance
        )
    }

    // MARK: - Method 2: Regularized DNG ColorMatrix1/2 fallback solver

    /// Estimates camera CSS from 1–2 DNG `ColorMatrix` tags by regularized linear inversion in a clean camera basis.
    ///
    /// Per Adobe DNG 1.7.1.0 Section 6, `ColorMatrix` maps D50-adapted CIE XYZ (PCS) to camera native RGB:
    /// `∫ S_c(λ) E_k(λ) R_j(λ) dλ ≈ (M_k · Bradford(W_k → D50) · XYZ(E_k, R_j))_c`.
    static func estimateFromColorMatrices(
        observations: [MatrixObservation],
        basis: Basis,
        regularization: Double = defaultMatrixRegularization,
        cameraModel: String = "unknown",
        provenance: String = "Regularized DNG ColorMatrix1/2 fallback solver"
    ) -> SensorCSSProfile? {
        guard basis.isValid,
            !observations.isEmpty,
            regularization >= 0, regularization.isFinite
        else { return nil }
        for obs in observations {
            guard obs.illuminantKelvin > 0, obs.illuminantKelvin.isFinite, isFinite(obs.colorMatrix) else { return nil }
        }

        let grid = basis.grid
        let n = grid.count
        let reflectances = UpsamplingComparison.syntheticReflectances(on: grid)
        let observer = grid.wavelengths.map(AnalyticObserver.xyz(nanometers:))

        struct PreparedSample {
            let weightedIlluminant: [Double]
            let targetCameraRGB: SIMD3<Double>
        }
        var samples: [PreparedSample] = []
        samples.reserveCapacity(observations.count * reflectances.count)
        for obs in observations {
            let context = SpectralContext(grid: grid, illuminantKelvin: obs.illuminantKelvin)
            let spd = grid.wavelengths.map { PlanckianIlluminant.relativePower(nanometers: $0, kelvin: obs.illuminantKelvin) }
            let whiteY = zip(observer, spd).reduce(0.0) { $0 + $1.0.y * $1.1 * grid.stepNanometers }
            guard whiteY > 0, whiteY.isFinite else { return nil }
            let spdScale = grid.stepNanometers / whiteY
            let adaptToD50 = bradfordAdaptation(from: context.whitePoint, to: d50PCSWhitePoint)
            for refl in reflectances {
                let xyzD50 = adaptToD50 * context.integrate(reflectance: refl)
                let targetCam = obs.colorMatrix * xyzD50
                let weighted = (0..<n).map { i in spd[i] * refl[i] * spdScale }
                samples.append(PreparedSample(weightedIlluminant: weighted, targetCameraRGB: targetCam))
            }
        }

        var estimated = [[Double]](repeating: [Double](repeating: 0.0, count: n), count: 3)
        var residuals = [Double](repeating: 0.0, count: 3)

        for c in 0..<3 {
            let comps = basis.components[c]
            let meanCurve = basis.mean[c]
            var columns = [[Double]](repeating: [], count: comps.count)
            var rhs: [Double] = []
            rhs.reserveCapacity(samples.count)

            for sample in samples {
                let targetCam = sample.targetCameraRGB[c]
                let meanResponse = meanCurve.dot(sample.weightedIlluminant)
                rhs.append(targetCam - meanResponse)
                for k in 0..<comps.count {
                    columns[k].append(comps[k].dot(sample.weightedIlluminant))
                }
            }

            let rawCurve: [Double]
            if comps.isEmpty {
                rawCurve = meanCurve.map { max(0.0, $0) }
            } else {
                guard let w = solveRidge(columns: columns, rhs: rhs, lambda: regularization) else { return nil }
                rawCurve = (0..<n).map { i in
                    max(0.0, meanCurve[i] + zip(w, comps).reduce(0.0) { $0 + $1.0 * $1.1[i] })
                }
            }
            estimated[c] = rawCurve

            // Evaluate residuals from the final clamped curve so clamping error is never understated.
            let errs = samples.map { sample in
                sample.targetCameraRGB[c] - rawCurve.dot(sample.weightedIlluminant)
            }
            residuals[c] = errs.rms
        }

        guard let peak = estimated.flatMap({ $0 }).max(), peak > 0, peak.isFinite,
            residuals.allSatisfy(\.isFinite)
        else { return nil }
        let normalized = estimated.map { ch in ch.map { $0 / peak } }
        let matrixValues = observations.flatMap { obs -> [Double] in
            let m = obs.colorMatrix
            return [obs.illuminantKelvin] + (0..<3).flatMap { r in (0..<3).map { c in m[c, r] } }
        }

        return SensorCSSProfile(
            cameraModel: cameraModel,
            method: .dngMatrixFallback,
            wavelengthsNanometers: grid.wavelengths,
            red: normalized[0],
            green: normalized[1],
            blue: normalized[2],
            channelRMSResiduals: residuals,
            inputSHA256: digest(matrixValues),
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

    /// Bradford chromatic adaptation matrix from `sourceWhite` XYZ to `targetWhite` XYZ.
    static func bradfordAdaptation(from sourceWhite: SIMD3<Double>, to targetWhite: SIMD3<Double>) -> simd_double3x3 {
        let m = bradfordConeFromXYZ
        let src = m * sourceWhite
        let dst = m * targetWhite
        let scale = simd_double3x3(diagonal: dst / src)
        return m.inverse * scale * m
    }

    // MARK: - Synthetic clean-room helpers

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

    /// Clean synthetic multi-camera training ensemble (varying peaks/widths, zero third-party curves) for self-checks.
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

    /// Simulates a DNG 1.7.1.0 Section 6 `ColorMatrix` (D50 PCS XYZ → camera native RGB) for a synthetic camera.
    static func simulateDNGColorMatrix(
        camera: [[Double]],
        grid: SpectralGrid = .standard,
        illuminantKelvin: Double
    ) -> simd_double3x3 {
        let reflectances = UpsamplingComparison.syntheticReflectances(on: grid)
        let context = SpectralContext(grid: grid, illuminantKelvin: illuminantKelvin)
        let spd = grid.wavelengths.map { PlanckianIlluminant.relativePower(nanometers: $0, kelvin: illuminantKelvin) }
        let observer = grid.wavelengths.map(AnalyticObserver.xyz(nanometers:))
        let whiteY = zip(observer, spd).reduce(0.0) { $0 + $1.0.y * $1.1 * grid.stepNanometers }
        let spdScale = grid.stepNanometers / whiteY
        let adaptToD50 = bradfordAdaptation(from: context.whitePoint, to: d50PCSWhitePoint)
        let xyzD50s = reflectances.map { adaptToD50 * context.integrate(reflectance: $0) }
        var rows: [SIMD3<Double>] = []
        for c in 0..<3 {
            let camVals = reflectances.map { refl -> Double in
                var acc = 0.0
                for i in 0..<grid.count { acc += camera[c][i] * spd[i] * refl[i] * spdScale }
                return acc
            }
            let cols = [xyzD50s.map(\.x), xyzD50s.map(\.y), xyzD50s.map(\.z)]
            let row = NormalEquations.solveLeastSquares(columns: cols, rhs: camVals) ?? [0, 0, 0]
            rows.append(SIMD3(row[0], row[1], row[2]))
        }
        return simd_double3x3(rows: rows)
    }

    /// Builds a clean multi-camera subspace (no third-party curves) via modified Gram–Schmidt orthonormalization.
    static func buildBasis(
        grid: SpectralGrid = .standard,
        cameras: [[[Double]]],
        maxComponents: Int = defaultMaxBasisComponents
    ) -> Basis? {
        let n = grid.count
        guard n > 0, !cameras.isEmpty, maxComponents >= 0 else { return nil }
        guard cameras.allSatisfy({ cam in cam.count == 3 && cam.allSatisfy({ $0.count == n && $0.allSatisfy(\.isFinite) }) })
        else { return nil }

        let count = Double(cameras.count)
        var means: [[Double]] = []
        var comps: [[[Double]]] = []

        for c in 0..<3 {
            let mean = (0..<n).map { i in cameras.reduce(0.0) { $0 + $1[c][i] } / count }
            means.append(mean)
            var ortho: [[Double]] = []
            if maxComponents > 0 {
                let centered = cameras.map { cam in (0..<n).map { i in cam[c][i] - mean[i] } }
                for v in centered {
                    if ortho.count >= maxComponents { break }
                    var residual = v
                    for u in ortho {
                        let proj = residual.dot(u)
                        residual = zip(residual, u).map { $0 - proj * $1 }
                    }
                    let norm = sqrt(residual.dot(residual))
                    if norm > orthogonalizationTolerance {
                        ortho.append(residual.map { $0 / norm })
                    }
                }
            }
            comps.append(ortho)
        }
        return Basis(grid: grid, mean: means, components: comps)
    }

    /// Ridge-regularized normal equations `(AᵀA + λI) x = Aᵀb`.
    private static func solveRidge(columns: [[Double]], rhs: [Double], lambda: Double) -> [Double]? {
        let p = columns.count
        guard p > 0 else { return [] }
        guard rhs.allSatisfy(\.isFinite),
            columns.allSatisfy({ $0.count == rhs.count && $0.allSatisfy(\.isFinite) })
        else { return nil }

        var ata = [[Double]](repeating: [Double](repeating: 0.0, count: p), count: p)
        var atb = [Double](repeating: 0.0, count: p)
        for i in 0..<p {
            atb[i] = columns[i].dot(rhs)
            for j in i..<p {
                let v = columns[i].dot(columns[j]) + (i == j ? lambda : 0.0)
                ata[i][j] = v
                ata[j][i] = v
            }
        }
        guard let solution = NormalEquations.solve(ata.flatMap { $0 }, atb),
            solution.allSatisfy(\.isFinite)
        else { return nil }
        return solution
    }

    /// Smooth Fourier basis `{1, cos(πu), sin(πu), ...}` on `u ∈ [-1, 1]` for grating diffraction efficiency.
    private static func fourierBasis(grid: SpectralGrid, count: Int) -> [[Double]] {
        let u = grid.normalizedCoordinates
        var basis: [[Double]] = [[Double](repeating: 1.0, count: grid.count)]
        var harmonic = 1
        while basis.count < count {
            let k = Double(harmonic)
            basis.append(u.map { cos(k * Double.pi * $0) })
            if basis.count < count { basis.append(u.map { sin(k * Double.pi * $0) }) }
            harmonic += 1
        }
        return basis
    }

    private static func isFinite(_ matrix: simd_double3x3) -> Bool {
        for c in 0..<3 {
            for r in 0..<3 where !matrix[c, r].isFinite { return false }
        }
        return true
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
