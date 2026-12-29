import EmulsionCore
import Foundation
import Testing
import simd

@testable import EmulsionFit

@Suite("iPhone sensor CSS estimation (MOV-207)")
struct SensorCSSTests {
    private let lamp = SensorCSSEstimator.syntheticWhiteLEDAndCFL()

    private func capture(_ camera: [[Double]], efficiency: [Double], noise: Double = 0) -> [[Double]] {
        camera.enumerated().map { c, channel in
            channel.indices.map { i in lamp[i] * efficiency[i] * channel[i] * (1 + noise * sin(Double(c * 31 + i * 17))) }
        }
    }

    private func matrices(
        of camera: [[Double]], kelvins: [Double] = [PlanckianIlluminant.cieAKelvin, PlanckianIlluminant.daylightCCT]
    ) throws -> [SensorCSSEstimator.MatrixObservation] {
        try kelvins.map {
            SensorCSSEstimator.MatrixObservation(
                illuminantKelvin: $0, colorMatrix: try specColorMatrix(camera: camera, grid: .standard, kelvin: $0))
        }
    }

    /// Curves off the training ensemble's average with uneven gains: the case where a capture alone goes wrong.
    @Test("Grating and ColorMatrix together recover uneven channel gains within 3%", arguments: 0..<4, [0, 0.01])
    func gratingRecoversUnevenGains(grating: Int, noise: Double) throws {
        let truth = SensorCSSEstimator.syntheticUnevenCamera()
        let efficiency = SensorCSSValidation.gratingEfficiencies(grid: .standard)[grating]
        let profile = try #require(
            SensorCSSEstimator.estimateFromGrating(
                lampSPD: lamp, observed: capture(truth, efficiency: efficiency, noise: noise), matrices: try matrices(of: truth)))
        let error = relativeError(profile, truth)
        #expect(error < 0.03, "got \(error)")
        #expect(profile.formatVersion == SensorCSSProfile.supportedFormatVersion)
        #expect(profile.inputSHA256.count == 64)
        #expect(profile.channelRMSResiduals.count == 3)
        #expect([profile.red, profile.green, profile.blue].joined().allSatisfy { $0 >= 0 && $0 <= 1 })
    }

    @Test("Neither the exposure nor the scale of a matrix changes a grating estimate", arguments: [1e-4, 1, 1e4])
    func gratingIgnoresScale(scale: Double) throws {
        let truth = SensorCSSEstimator.syntheticUnevenCamera()
        let efficiency = SensorCSSValidation.gratingEfficiencies(grid: .standard)[1]
        let observed = capture(truth, efficiency: efficiency)
        let tags = try matrices(of: truth)
        let reference = try #require(SensorCSSEstimator.estimateFromGrating(lampSPD: lamp, observed: observed, matrices: tags))
        let scaled = try #require(
            SensorCSSEstimator.estimateFromGrating(
                lampSPD: lamp, observed: observed.map { channel in channel.map { $0 * scale } },
                matrices: [
                    tags[0], .init(illuminantKelvin: tags[1].illuminantKelvin, colorMatrix: scale * tags[1].colorMatrix),
                ]))
        #expect(relativeError(scaled, [reference.red, reference.green, reference.blue]) < 1e-9)
    }

    /// Both cases pass every other guard, so this is the only test of `maximumMatrixMisfit`.
    @Test("Clearly wrong ColorMatrix entries are rejected, slightly wrong ones are not", arguments: [(0.001, true), (0.03, false)])
    func gratingChecksMatrixMisfit(entryError: Double, isAccepted: Bool) throws {
        let truth = SensorCSSEstimator.syntheticUnevenCamera()
        let observed = capture(truth, efficiency: SensorCSSValidation.gratingEfficiencies(grid: .standard)[0])
        let disturbed = try matrices(of: truth).enumerated().map { k, tag in
            let largest = tag.matrixEntries.map(abs).max() ?? 0
            var matrix = tag.colorMatrix
            for i in 0..<9 { matrix[i % 3, i / 3] += (i + k).isMultiple(of: 2) ? entryError * largest : -entryError * largest }
            return SensorCSSEstimator.MatrixObservation(illuminantKelvin: tag.illuminantKelvin, colorMatrix: matrix)
        }
        let profile = SensorCSSEstimator.estimateFromGrating(lampSPD: lamp, observed: observed, matrices: disturbed)
        #expect((profile != nil) == isAccepted)
        #expect(SensorCSSEstimator.estimateFromGrating(lampSPD: lamp, observed: observed, matrices: []) == nil)
    }

    private func cameraFile(license: String, maker: String = "Maker", curves: [[Double]], dropping missing: Double? = nil) throws -> Data {
        var table: [String: [Double]] = [:]
        for (i, wavelength) in SpectralGrid.standard.wavelengths.enumerated() where wavelength != missing {
            table[String(Int(wavelength))] = curves.map { $0[i] }
        }
        return try JSONSerialization.data(withJSONObject: [
            "header": ["manufacturer": maker, "license": license],
            "spectral_data": ["index": ["main": ["R", "G", "B"]], "data": ["main": table]],
        ])
    }

    @Test("Camera files load only with an Apache-2.0 license and every wavelength")
    func measuredCameraLoading() throws {
        let curves = SensorCSSEstimator.syntheticUnevenCamera()
        let camera = try MeasuredCamera(json: cameraFile(license: "Apache-2.0", curves: curves), file: "a.json")
        #expect(camera.maker == "Maker")
        #expect(camera.curves == curves)
        #expect(throws: FitError.self) { try MeasuredCamera(json: cameraFile(license: "CC-BY-NC-4.0", curves: curves), file: "a.json") }
        #expect(throws: FitError.self) {
            try MeasuredCamera(json: cameraFile(license: "Apache-2.0", curves: curves, dropping: 500), file: "a.json")
        }
        #expect(throws: FitError.self) { try MeasuredCamera(json: Data("{}".utf8), file: "a.json") }
    }

    @Test("Validation scores every simulated capture, holding out the camera's maker")
    func validationScoresHeldOutCameras() throws {
        let cameras = SensorCSSEstimator.syntheticTrainingEnsemble().enumerated().map { i, curves in
            MeasuredCamera(maker: "Maker \(i % 2)", curves: curves)
        }
        let validation = try SensorCSSValidation(cameras: cameras)
        #expect(validation.matrixOnly.attempts == cameras.count)
        #expect(validation.foreignTags.attempts == cameras.count * cameras.count / 2)
        let medians = Dictionary(uniqueKeysWithValues: validation.grating.map { ($0.setup.name, $0.score.median) })
        let ideal = try #require(medians["ideal"])
        #expect(ideal < 0.03)
        for fault in ["wavelengths off by 2 nm", "10 nm slit blur"] { #expect(try #require(medians[fault]) > ideal) }
        #expect(validation.markdown().contains("6 measured cameras"))
        #expect(throws: FitError.self) { try SensorCSSValidation(cameras: Array(cameras.prefix(1))) }
    }

    private func relativeError(_ profile: SensorCSSProfile, _ truth: [[Double]]) -> Double {
        SensorCSSEstimator.relativeSpectralError(estimated: [profile.red, profile.green, profile.blue], truth: truth)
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
            (PlanckianIlluminant.cieAKelvin, 1.0), (PlanckianIlluminant.daylightCCT, secondMatrixScale),
        ].map { kelvin, scale in
            SensorCSSEstimator.MatrixObservation(
                illuminantKelvin: kelvin, colorMatrix: scale * (try specColorMatrix(camera: truth, grid: grid, kelvin: kelvin)))
        }
        let both = try #require(SensorCSSEstimator.estimateFromColorMatrices(observations: observations, basis: basis))
        #expect(relativeError(both, truth) < 0.12, "got \(relativeError(both, truth))")
        let one = try #require(SensorCSSEstimator.estimateFromColorMatrices(observations: [observations[1]], basis: basis))
        #expect(
            relativeError(one, truth) < SensorCSSEstimator.averageShapeError(basis: basis, truth: truth), "got \(relativeError(one, truth))"
        )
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
        let camera = SensorCSSEstimator.syntheticUnevenCamera(grid: grid)
        for sign in [0.0, -1.0] {
            var broken = camera
            broken[channel] = camera[channel].map { $0 * sign }
            for readNoise in [0, 0.001, -0.001] {
                let observed = broken.enumerated().map { c, curve in
                    curve.indices.map { i in lamp[i] * curve[i] + readNoise * sin(Double(c * 31 + i * 17)) + readNoise }
                }
                #expect(
                    SensorCSSEstimator.estimateFromGrating(lampSPD: lamp, observed: observed, matrices: try matrices(of: camera)) == nil)
            }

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
        let tags = try matrices(of: SensorCSSEstimator.syntheticUnevenCamera())
        let zeros = [[Double]](repeating: [Double](repeating: 0.0, count: grid.count), count: 3)
        #expect(SensorCSSEstimator.estimateFromGrating(lampSPD: lamp, observed: zeros, matrices: tags) == nil)
        #expect(
            SensorCSSEstimator.estimateFromGrating(
                lampSPD: [Double](repeating: 0.0, count: grid.count), observed: zeros, matrices: tags) == nil
        )

        var nanObserved = zeros
        nanObserved[0][0] = .nan
        #expect(SensorCSSEstimator.estimateFromGrating(lampSPD: lamp, observed: nanObserved, matrices: tags) == nil)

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
        #expect((decoded.relativeSpectralError ?? 1) < 0.03)
    }
}
