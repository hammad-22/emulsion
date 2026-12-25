import Foundation
import Testing
import simd

@testable import EmulsionFit

@Suite("iPhone sensor CSS estimation (MOV-207)")
struct SensorCSSTests {
    @Test("Diffraction-grating solver recovers synthetic camera CSS within < 3% RE under unknown efficiency")
    func gratingSolverRecoversSyntheticCSS() throws {
        let grid = SpectralGrid.standard
        let basis = try #require(
            SensorCSSEstimator.buildBasis(grid: grid, cameras: SensorCSSEstimator.syntheticTrainingEnsemble(grid: grid))
        )
        let truth = SensorCSSEstimator.syntheticCamera(grid: grid, redCenter: 605, greenCenter: 535, blueCenter: 455)
        let lamp = SensorCSSEstimator.syntheticWhiteLEDAndCFL(grid: grid)
        let trueEta = grid.normalizedCoordinates.map { u in
            0.85 + 0.18 * cos(Double.pi * u) + 0.09 * sin(2 * Double.pi * u) - 0.05 * cos(2 * Double.pi * u)
        }
        let observed = truth.map { channel in
            zip(zip(lamp, trueEta), channel).map { $0.0.0 * $0.0.1 * $0.1 }
        }

        let profile = try #require(
            SensorCSSEstimator.estimateFromGrating(
                lampSPD: lamp,
                observed: observed,
                basis: basis,
                cameraModel: "synthetic-iphone-bayer"
            )
        )
        let re = SensorCSSEstimator.relativeSpectralError(
            estimated: [profile.red, profile.green, profile.blue],
            truth: truth
        )
        #expect(re < 0.03, "expected grating RE < 3%, got \(re * 100)%")
        #expect(profile.formatVersion == SensorCSSProfile.supportedFormatVersion)
        #expect(profile.inputSHA256.count == 64)
        #expect(profile.channelRMSResiduals.count == 3)
        #expect(profile.channelRMSResiduals.allSatisfy { $0.isFinite && $0 < 1e-2 })
        #expect(profile.red.allSatisfy { $0 >= 0 && $0.isFinite })
        #expect(profile.green.allSatisfy { $0 >= 0 && $0.isFinite })
        #expect(profile.blue.allSatisfy { $0 >= 0 && $0.isFinite })
    }

    @Test("Grating solver is scale-invariant across 1e-4× and 1e4× exposure scales and robust to noise")
    func gratingSolverScaleInvarianceAndNoise() throws {
        let grid = SpectralGrid.standard
        let basis = try #require(
            SensorCSSEstimator.buildBasis(grid: grid, cameras: SensorCSSEstimator.syntheticTrainingEnsemble(grid: grid))
        )
        let truth = SensorCSSEstimator.syntheticCamera(grid: grid, redCenter: 605, greenCenter: 535, blueCenter: 455)
        let lamp = SensorCSSEstimator.syntheticWhiteLEDAndCFL(grid: grid)
        let trueEta = grid.normalizedCoordinates.map { u in 0.90 + 0.15 * cos(Double.pi * u) }
        let baseObserved = truth.map { channel in
            zip(zip(lamp, trueEta), channel).map { $0.0.0 * $0.0.1 * $0.1 }
        }

        for scale in [1e-4, 1.0, 1e4] {
            let scaled = baseObserved.map { ch in ch.map { $0 * scale } }
            let profile = try #require(
                SensorCSSEstimator.estimateFromGrating(lampSPD: lamp, observed: scaled, basis: basis)
            )
            let re = SensorCSSEstimator.relativeSpectralError(
                estimated: [profile.red, profile.green, profile.blue], truth: truth)
            #expect(re < 0.03, "scale \(scale): expected RE < 3%, got \(re * 100)%")
            #expect(profile.channelRMSResiduals.allSatisfy { $0.isFinite && $0 < 1e-2 })
        }

        // Deterministic ±1% sensor noise across channels.
        let noisy = baseObserved.enumerated().map { c, ch in
            ch.enumerated().map { i, v in
                max(0.0, v * (1.0 + 0.01 * sin(Double(c * 31 + i * 17))))
            }
        }
        let noisyProfile = try #require(
            SensorCSSEstimator.estimateFromGrating(lampSPD: lamp, observed: noisy, basis: basis)
        )
        let noisyRE = SensorCSSEstimator.relativeSpectralError(
            estimated: [noisyProfile.red, noisyProfile.green, noisyProfile.blue], truth: truth)
        #expect(noisyRE < 0.04, "noisy grating RE should stay < 4%, got \(noisyRE * 100)%")
    }

    private func relativeError(_ profile: SensorCSSProfile, _ truth: [[Double]]) -> Double {
        SensorCSSEstimator.relativeSpectralError(estimated: [profile.red, profile.green, profile.blue], truth: truth)
    }

    /// The score for not solving at all. Without it, a camera close to the ensemble's average passes any bound.
    private func averageCameraError(_ basis: SensorCSSEstimator.Basis, _ truth: [[Double]]) -> Double {
        SensorCSSEstimator.relativeSpectralError(estimated: basis.mean, truth: truth)
    }

    /// Fitted here rather than by `simulateDNGColorMatrix`, so a wrong convention can't cancel out: XYZ under the
    /// illuminant itself, as DNG 1.7.1.0 chapter 6 defines `ColorMatrix` (pp. 101–102).
    private func specColorMatrix(camera: [[Double]], grid: SpectralGrid, kelvin: Double) throws -> simd_double3x3 {
        let context = SpectralContext(grid: grid, illuminantKelvin: kelvin)
        let light = grid.wavelengths.map { PlanckianIlluminant.relativePower(nanometers: $0, kelvin: kelvin) }
        let reflectances = UpsamplingComparison.syntheticReflectances(on: grid)
        let xyz = reflectances.map { context.integrate(reflectance: $0) }
        let rows = try camera.map { channel in
            let rgb = reflectances.map { r in grid.wavelengths.indices.reduce(0.0) { $0 + channel[$1] * light[$1] * r[$1] } }
            let row = try #require(
                NormalEquations.solveLeastSquares(columns: [xyz.map(\.x), xyz.map(\.y), xyz.map(\.z)], rhs: rgb))
            return SIMD3(row[0], row[1], row[2])
        }
        return simd_double3x3(rows: rows)
    }

    @Test("ColorMatrix fallback follows the DNG convention, at any scale of each matrix", arguments: [0.01, 1.0, 40.0])
    func colorMatrixFallbackFollowsDNGConvention(secondMatrixScale: Double) throws {
        let grid = SpectralGrid.standard
        let basis = try #require(
            SensorCSSEstimator.buildBasis(grid: grid, cameras: SensorCSSEstimator.syntheticTrainingEnsemble(grid: grid)))
        let truth = SensorCSSEstimator.syntheticUnevenCamera(grid: grid)
        let observations = try [
            (PlanckianIlluminant.tungstenCCT, 1.0), (PlanckianIlluminant.daylightCCT, secondMatrixScale),
        ].map { kelvin, scale in
            SensorCSSEstimator.MatrixObservation(
                illuminantKelvin: kelvin, colorMatrix: scale * (try specColorMatrix(camera: truth, grid: grid, kelvin: kelvin)))
        }
        let both = try #require(SensorCSSEstimator.estimateFromColorMatrices(observations: observations, basis: basis))
        #expect(relativeError(both, truth) < 0.12, "got \(relativeError(both, truth))")
        let one = try #require(SensorCSSEstimator.estimateFromColorMatrices(observations: [observations[1]], basis: basis))
        // One matrix is only 9 numbers, so it gets the looser bound: half the error of guessing the average camera.
        #expect(relativeError(one, truth) < averageCameraError(basis, truth) / 2, "got \(relativeError(one, truth))")
    }

    @Test("Grating solver recovers uneven channel gains under strongly varying efficiency", arguments: [0, 1, 2])
    func gratingSolverHandlesEfficiencyAndGains(efficiency: Int) throws {
        let grid = SpectralGrid.standard
        let basis = try #require(
            SensorCSSEstimator.buildBasis(grid: grid, cameras: SensorCSSEstimator.syntheticTrainingEnsemble(grid: grid)))
        let truth = SensorCSSEstimator.syntheticUnevenCamera(grid: grid)
        let lamp = SensorCSSEstimator.syntheticWhiteLEDAndCFL(grid: grid)
        let eta = grid.normalizedCoordinates.map { u in
            [1.0, 0.6 + 0.35 * u, exp(-0.5 * pow((u + 0.3) / 0.7, 2))][efficiency]
        }
        for noise in [0, 0.01] {
            let observed = truth.enumerated().map { c, channel in
                channel.indices.map { i in
                    lamp[i] * eta[i] * channel[i] * (1 + noise * sin(Double(c * 31 + i * 17)))
                }
            }
            let profile = try #require(
                SensorCSSEstimator.estimateFromGrating(lampSPD: lamp, observed: observed, basis: basis))
            let error = relativeError(profile, truth)
            #expect(error < averageCameraError(basis, truth) / 2, "noise \(noise): got \(error)")
        }
    }

    @Test("A training camera's exposure doesn't change the basis")
    func basisIgnoresTrainingExposure() throws {
        let grid = SpectralGrid.standard
        let cameras = SensorCSSEstimator.syntheticTrainingEnsemble(grid: grid)
        var brighter = cameras
        brighter[2] = cameras[2].map { channel in channel.map { $0 * 100 } }
        let basis = try #require(SensorCSSEstimator.buildBasis(grid: grid, cameras: cameras))
        let other = try #require(SensorCSSEstimator.buildBasis(grid: grid, cameras: brighter))
        #expect(SensorCSSEstimator.relativeSpectralError(estimated: other.mean, truth: basis.mean) < 1e-12)
        for (a, b) in zip(basis.components.joined(), other.components.joined()) {
            #expect(zip(a, b).allSatisfy { abs($0 - $1) < 1e-9 })
        }
    }

    @Test("A channel with no signal is rejected, not returned as zeros", arguments: 0..<3)
    func missingChannelIsRejected(channel: Int) throws {
        let grid = SpectralGrid.standard
        let basis = try #require(
            SensorCSSEstimator.buildBasis(grid: grid, cameras: SensorCSSEstimator.syntheticTrainingEnsemble(grid: grid)))
        let lamp = SensorCSSEstimator.syntheticWhiteLEDAndCFL(grid: grid)
        let camera = SensorCSSEstimator.syntheticUnevenCamera(grid: grid)
        for sign in [0.0, -1.0] {
            var broken = camera
            broken[channel] = camera[channel].map { $0 * sign }
            let observed = broken.map { curve in zip(lamp, curve).map { $0 * $1 } }
            #expect(SensorCSSEstimator.estimateFromGrating(lampSPD: lamp, observed: observed, basis: basis) == nil)

            let kelvin = PlanckianIlluminant.daylightCCT
            let matrix = try specColorMatrix(camera: broken, grid: grid, kelvin: kelvin)
            let observation = SensorCSSEstimator.MatrixObservation(illuminantKelvin: kelvin, colorMatrix: matrix)
            #expect(SensorCSSEstimator.estimateFromColorMatrices(observations: [observation], basis: basis) == nil)
        }
    }

    @Test("Invalid inputs, edge cases, and malformed profile JSON are rejected cleanly")
    func invalidInputsAndProfileValidation() throws {
        let grid = SpectralGrid.standard
        let cameras = SensorCSSEstimator.syntheticTrainingEnsemble(grid: grid)
        #expect(SensorCSSEstimator.buildBasis(grid: grid, cameras: []) == nil)
        #expect(SensorCSSEstimator.buildBasis(grid: grid, cameras: cameras, maxComponents: -1) == nil)

        // maxComponents == 0 must yield 0 basis components per channel (regression for off-by-one).
        let zeroCompBasis = try #require(SensorCSSEstimator.buildBasis(grid: grid, cameras: cameras, maxComponents: 0))
        #expect(zeroCompBasis.components.allSatisfy { $0.isEmpty })

        let validBasis = try #require(SensorCSSEstimator.buildBasis(grid: grid, cameras: cameras))
        let lamp = SensorCSSEstimator.syntheticWhiteLEDAndCFL(grid: grid)
        let zeros = [[Double]](repeating: [Double](repeating: 0.0, count: grid.count), count: 3)
        #expect(SensorCSSEstimator.estimateFromGrating(lampSPD: lamp, observed: zeros, basis: validBasis) == nil)
        #expect(
            SensorCSSEstimator.estimateFromGrating(
                lampSPD: [Double](repeating: 0.0, count: grid.count), observed: zeros, basis: validBasis) == nil
        )

        var nanObserved = zeros
        nanObserved[0][0] = .nan
        #expect(SensorCSSEstimator.estimateFromGrating(lampSPD: lamp, observed: nanObserved, basis: validBasis) == nil)

        // Invalid illuminantKelvin or NaN matrix entries must be rejected.
        let badKelvin = SensorCSSEstimator.MatrixObservation(illuminantKelvin: 0, colorMatrix: matrix_identity_double3x3)
        #expect(SensorCSSEstimator.estimateFromColorMatrices(observations: [badKelvin], basis: validBasis) == nil)

        let nanMatrix = simd_double3x3(rows: [SIMD3(.nan, 0, 0), SIMD3(0, 1, 0), SIMD3(0, 0, 1)])
        let badMatrix = SensorCSSEstimator.MatrixObservation(illuminantKelvin: 5500, colorMatrix: nanMatrix)
        #expect(SensorCSSEstimator.estimateFromColorMatrices(observations: [badMatrix], basis: validBasis) == nil)

        // Mismatched channel structure in relativeSpectralError must return NaN.
        #expect(SensorCSSEstimator.relativeSpectralError(estimated: [[1, 2, 3]], truth: [[1], [2], [3]]).isNaN)

        // SensorCSSProfile Decodable rejects unsupported formatVersion and mismatched channel lengths.
        let badVersionJSON = """
            {"formatVersion":99,"cameraModel":"x","method":"diffraction-grating","wavelengthsNanometers":[400],
            "red":[1],"green":[1],"blue":[1],"channelRMSResiduals":[0,0,0],"inputSHA256":"abc","provenance":"p"}
            """
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(SensorCSSProfile.self, from: Data(badVersionJSON.utf8))
        }
        let badLengthJSON = """
            {"formatVersion":1,"cameraModel":"x","method":"diffraction-grating","wavelengthsNanometers":[400,500],
            "red":[1],"green":[1,1],"blue":[1,1],"channelRMSResiduals":[0,0,0],"inputSHA256":"abc","provenance":"p"}
            """
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(SensorCSSProfile.self, from: Data(badLengthJSON.utf8))
        }
    }

    @Test("emulsion-fit sensor --help, CLI error validation, and deterministic JSON output")
    func cliSensorHelpAndDeterministicOutput() throws {
        let help = try FitTool.perform(try FitCommand(arguments: ["sensor", "--help"]))
        #expect(help.succeeded)
        #expect(help.text.contains("emulsion-fit sensor"))

        #expect(throws: CommandLineError.self) { _ = try FitCommand(arguments: ["sensor", "--unknown"]) }
        #expect(throws: CommandLineError.self) { _ = try FitCommand(arguments: ["sensor", "--out"]) }
        #expect(throws: CommandLineError.self) { _ = try FitCommand(arguments: ["sensor", "--bogus", "--help"]) }

        let dir = FileManager.default.temporaryDirectory.appending(path: "emulsion-sensor-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        func run() throws -> Data {
            let outcome = try FitTool.perform(try FitCommand(arguments: ["sensor", "--out", dir.path]))
            #expect(outcome.succeeded)
            #expect(outcome.text.contains("dng-color-matrix"))
            return try Data(contentsOf: dir.appending(path: "sensor-css-profile.json"))
        }
        let first = try run()
        let second = try run()
        #expect(first == second)

        let decoded = try JSONDecoder().decode(SensorCSSProfile.self, from: first)
        #expect(decoded.formatVersion == SensorCSSProfile.supportedFormatVersion)
        #expect((decoded.relativeSpectralError ?? 1) < 0.15)
    }
}
