import Foundation
import Testing
import simd

@testable import EmulsionFit

@Suite("iPhone sensor CSS estimation (MOV-207)")
struct SensorCSSTests {
    @Test("Makabe 2025 diffraction-grating solver recovers synthetic camera CSS within < 3% RE under unknown efficiency")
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
        #expect(re < 0.03, "expected Makabe grating RE < 3%, got \(re * 100)%")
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

    @Test("Regularized DNG ColorMatrix1/2 (D50 PCS) fallback recovers held-out cameras within < 12% median RE")
    func colorMatrixFallbackRecoversHeldOutCameras() throws {
        let grid = SpectralGrid.standard
        let basis = try #require(
            SensorCSSEstimator.buildBasis(
                grid: grid, cameras: SensorCSSEstimator.syntheticTrainingEnsemble(grid: grid), maxComponents: 5)
        )

        let heldOutCameras: [[[Double]]] = [
            SensorCSSEstimator.syntheticCamera(
                grid: grid, redCenter: 606, greenCenter: 535, blueCenter: 456, redWidth: 36, greenWidth: 42, blueWidth: 34),
            SensorCSSEstimator.syntheticCamera(
                grid: grid, redCenter: 601, greenCenter: 533, blueCenter: 454, redWidth: 35, greenWidth: 41, blueWidth: 33),
            SensorCSSEstimator.syntheticCamera(
                grid: grid, redCenter: 609, greenCenter: 539, blueCenter: 459, redWidth: 37, greenWidth: 43, blueWidth: 35),
        ]

        var errors: [Double] = []
        for cam in heldOutCameras {
            let obs = [
                SensorCSSEstimator.MatrixObservation(
                    illuminantKelvin: PlanckianIlluminant.tungstenCCT,
                    colorMatrix: SensorCSSEstimator.simulateDNGColorMatrix(
                        camera: cam, grid: grid, illuminantKelvin: PlanckianIlluminant.tungstenCCT)
                ),
                SensorCSSEstimator.MatrixObservation(
                    illuminantKelvin: PlanckianIlluminant.daylightCCT,
                    colorMatrix: SensorCSSEstimator.simulateDNGColorMatrix(
                        camera: cam, grid: grid, illuminantKelvin: PlanckianIlluminant.daylightCCT)
                ),
            ]
            let profile = try #require(
                SensorCSSEstimator.estimateFromColorMatrices(observations: obs, basis: basis, cameraModel: "held-out")
            )
            #expect(profile.channelRMSResiduals.count == 3)
            #expect(profile.channelRMSResiduals.allSatisfy { $0.isFinite && $0 < 0.05 })
            let re = SensorCSSEstimator.relativeSpectralError(
                estimated: [profile.red, profile.green, profile.blue], truth: cam)
            errors.append(re)
        }

        let sorted = errors.sorted()
        let medianRE = sorted[sorted.count / 2]
        #expect(medianRE < 0.12, "expected DNG ColorMatrix fallback median RE < 12%, got \(medianRE * 100)%")

        // Single-illuminant observation should also succeed cleanly.
        let singleObs = [
            SensorCSSEstimator.MatrixObservation(
                illuminantKelvin: PlanckianIlluminant.daylightCCT,
                colorMatrix: SensorCSSEstimator.simulateDNGColorMatrix(
                    camera: heldOutCameras[0], grid: grid, illuminantKelvin: PlanckianIlluminant.daylightCCT)
            )
        ]
        let singleProfile = try #require(
            SensorCSSEstimator.estimateFromColorMatrices(observations: singleObs, basis: basis, cameraModel: "single-illuminant")
        )
        #expect(singleProfile.channelRMSResiduals.allSatisfy { $0.isFinite })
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
            {"formatVersion":99,"cameraModel":"x","method":"makabe-grating-2025","wavelengthsNanometers":[400],
            "red":[1],"green":[1],"blue":[1],"channelRMSResiduals":[0,0,0],"inputSHA256":"abc","provenance":"p"}
            """
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(SensorCSSProfile.self, from: Data(badVersionJSON.utf8))
        }
        let badLengthJSON = """
            {"formatVersion":1,"cameraModel":"x","method":"makabe-grating-2025","wavelengthsNanometers":[400,500],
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
            #expect(outcome.text.contains("dng-matrix-fallback"))
            return try Data(contentsOf: dir.appending(path: "sensor-css-profile.json"))
        }
        let first = try run()
        let second = try run()
        #expect(first == second)

        let decoded = try JSONDecoder().decode(SensorCSSProfile.self, from: first)
        #expect(decoded.formatVersion == SensorCSSProfile.supportedFormatVersion)
        #expect((decoded.relativeSpectralError ?? 1) < 0.03)
    }
}
