import EmulsionCore
import Foundation
import Testing
import simd

@testable import EmulsionFit

@Suite("Spectral upsampling (MOV-205)")
struct SpectralUpsamplingTests {
    let context = SpectralContext()

    @Test("Analytic observer and Planckian illuminant integrate unit reflectance to exact white")
    func unitReflectanceIntegratesToWhite() {
        let white = [Double](repeating: 1, count: context.grid.count)
        let xyz = context.integrate(reflectance: white)
        #expect(abs(xyz.y - 1.0) < 1e-12)
        for gamut in SpectralGamut.allCases {
            let rgb = context.rgb(fromReflectance: white, gamut: gamut)
            #expect(simd_length(rgb - SIMD3(1, 1, 1)) < 1e-12)
        }
    }

    @Test(
        "Both upsamplers achieve < 1e-3 RGB round-trip error and stay in [0, 1] across sRGB and Display P3",
        arguments: SpectralUpsamplingMethod.allCases)
    func sRGBAndDisplayP3RoundTrip(method: SpectralUpsamplingMethod) {
        let upsampler = SpectralUpsampler(method: method, context: context)

        for gamut in [SpectralGamut.sRGB, .displayP3] {
            for color in UpsamplingComparison.standardTestColors {
                let result = upsampler.upsample(rgb: color, gamut: gamut)
                #expect(result.reflectance.count == context.grid.count)
                #expect(result.reflectance.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 1 })
                #expect(result.roundTripRGBError < 1e-3, "\(method.rawValue) \(gamut.rawValue) \(color): err=\(result.roundTripRGBError)")
            }
        }
    }

    @Test("Both upsamplers handle Rec.2020 interior colors with bounded [0, 1] spectra", arguments: SpectralUpsamplingMethod.allCases)
    func rec2020InteriorColors(method: SpectralUpsamplingMethod) {
        let upsampler = SpectralUpsampler(method: method, context: context)
        let interiorRec2020: [SIMD3<Double>] = [
            SIMD3(0.18, 0.18, 0.18),
            SIMD3(0.70, 0.15, 0.15),
            SIMD3(0.15, 0.70, 0.15),
            SIMD3(0.15, 0.15, 0.70),
            SIMD3(0.58, 0.36, 0.25),
        ]
        for color in interiorRec2020 {
            let result = upsampler.upsample(rgb: color, gamut: .rec2020)
            #expect(result.reflectance.allSatisfy { $0 >= 0 && $0 <= 1 })
            #expect(result.roundTripRGBError < 1e-3, "\(method.rawValue) rec2020 \(color): err=\(result.roundTripRGBError)")
        }
    }

    @Test("HDR values (> 1.0) factor luminance cleanly while keeping reflectance in [0, 1]", arguments: SpectralUpsamplingMethod.allCases)
    func hdrLuminanceFactorization(method: SpectralUpsamplingMethod) {
        let upsampler = SpectralUpsampler(method: method, context: context)
        let hdr = SIMD3(4.5, 2.1, 0.75)
        let result = upsampler.upsample(rgb: hdr, gamut: .displayP3)
        #expect(result.converged)
        #expect(result.luminanceScale >= 4.5)
        #expect(result.reflectance.allSatisfy { $0 >= 0 && $0 <= 1 })
        let reconstructed = context.rgb(fromReflectance: result.reflectance, gamut: .displayP3) * result.luminanceScale
        let relativeError = simd_length(reconstructed - hdr) / hdr.max()
        #expect(relativeError < 1e-3)
        #expect(result.roundTripRGBError < 1e-3)
    }

    @Test("HDR headroom solves saturated HDR colors that exceed [0, 1] at peak scale", arguments: SpectralUpsamplingMethod.allCases)
    func hdrHeadroomRecoversSaturatedDisplayP3(method: SpectralUpsamplingMethod) {
        let upsampler = SpectralUpsampler(method: method, context: context)
        let hdr = SIMD3(2.0, 0.1, 0.1)
        let result = upsampler.upsample(rgb: hdr, gamut: .displayP3)
        #expect(result.converged)
        #expect(result.luminanceScale > 2.0)
        #expect(result.reflectance.allSatisfy { $0 >= 0 && $0 <= 1 })
        let reconstructed = context.rgb(fromReflectance: result.reflectance, gamut: .displayP3) * result.luminanceScale
        let relativeError = simd_length(reconstructed - hdr) / hdr.max()
        #expect(relativeError < 1e-3, "\(method.rawValue): relativeError=\(relativeError)")
        #expect(result.roundTripRGBError < 1e-3)
    }

    @Test("Brightness continuation solves dark saturated interior sRGB colors", arguments: SpectralUpsamplingMethod.allCases)
    func darkSaturatedSRGBColorsConverge(method: SpectralUpsamplingMethod) {
        let upsampler = SpectralUpsampler(method: method, context: context)
        let darkTargets: [SIMD3<Double>] = [
            SIMD3(0.0001, 0.0005, 0.02),
            SIMD3(0.02, 0.0001, 0.005),
        ]
        for color in darkTargets {
            let result = upsampler.upsample(rgb: color, gamut: .sRGB)
            #expect(result.converged, "\(method.rawValue) \(color) did not converge: err=\(result.roundTripRGBError)")
            #expect(result.reflectance.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 1 })
            #expect(result.roundTripRGBError < 1e-3, "\(method.rawValue) \(color): err=\(result.roundTripRGBError)")
        }
    }

    @Test("Peters mirrored m = 2 basis does not force equal 380 nm and 780 nm endpoints")
    func petersMirroredBasisAvoidsPeriodicWraparound() {
        let upsampler = SpectralUpsampler(method: .petersMese, context: context)
        let sigmoid = context.grid.wavelengths.map { lambda in
            0.08 + 0.82 / (1 + exp(-0.025 * (lambda - 520.0)))
        }
        let rgb = context.rgb(fromReflectance: sigmoid, gamut: .displayP3)
        let fit = upsampler.upsample(rgb: rgb, gamut: .displayP3)
        #expect(fit.converged)
        #expect(fit.roundTripRGBError < 1e-3)
        #expect(abs(fit.reflectance.first! - fit.reflectance.last!) > 0.2)
        #expect(fit.reflectance.last! > fit.reflectance.first!)
    }

    @Test("Jakob–Hanika minimizes CIE76 ΔE on out-of-solid Rec.2020 red (Eq. 1)")
    func jakobHanikaMinimizesDeltaE76OnBoundary() {
        let upsampler = SpectralUpsampler(method: .jakobHanika, context: context)
        let result = upsampler.upsample(rgb: SIMD3(0.85, 0.05, 0.05), gamut: .rec2020)
        #expect(!result.converged)
        #expect(result.reflectance.allSatisfy { $0 >= 0 && $0 <= 1 })
        #expect(result.roundTripDeltaE76 < 17.0, "expected CIE76-optimized ΔE < 17, got \(result.roundTripDeltaE76)")
    }

    @Test("Extreme finite HDR inputs do not overflow RGB error", arguments: SpectralUpsamplingMethod.allCases)
    func extremeFiniteHDRStaysFinite(method: SpectralUpsamplingMethod) {
        let upsampler = SpectralUpsampler(method: method, context: context)
        let result = upsampler.upsample(rgb: SIMD3(1e200, 5e199, 2e199), gamut: .sRGB)
        #expect(result.converged)
        #expect(result.roundTripRGBError.isFinite && result.roundTripRGBError < 1e-3)
        #expect(result.reflectance.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 1 })
    }

    @Test("Context white point matches Planckian 6504 K chromaticity (distinct from D65)")
    func contextWhitePointMatchesPlanckianChromaticity() {
        let wp = context.whitePoint
        let sum = wp.x + wp.y + wp.z
        let x = wp.x / sum
        let y = wp.y / sum
        #expect(abs(x - 0.313341) < 1e-4)
        #expect(abs(y - 0.323821) < 1e-4)
    }

    @Test("Comparison report covers every gamut and method and recovers synthetic reflectances")
    func comparisonReportPassesItsChecks() {
        let report = UpsamplingComparison.run(context: context)
        #expect(report.gamutSummaries.count == SpectralGamut.allCases.count * SpectralUpsamplingMethod.allCases.count)
        #expect(report.syntheticSummaries.count == SpectralUpsamplingMethod.allCases.count)
        for summary in report.gamutSummaries {
            #expect(summary.allBoundedUnitInterval)
        }
        for summary in report.syntheticSummaries {
            #expect(summary.maxRGBError < 1e-3)
            #expect(summary.meanSpectralRMSE < 0.15)
        }
    }

    @Test("Non-finite, black, and negative out-of-gamut RGB inputs remain finite and bounded", arguments: SpectralUpsamplingMethod.allCases)
    func edgeCaseInputsStayFiniteAndBounded(method: SpectralUpsamplingMethod) {
        let upsampler = SpectralUpsampler(method: method, context: context)
        let edgeCases: [SIMD3<Double>] = [
            SIMD3(0, 0, 0),
            SIMD3(-0.1, 0.4, 0.2),
            SIMD3(.nan, 0.5, 0.5),
            SIMD3(.infinity, 0.5, 0.2),
        ]
        for color in edgeCases {
            let result = upsampler.upsample(rgb: color, gamut: .displayP3)
            #expect(result.luminanceScale.isFinite && result.luminanceScale >= 1)
            #expect(result.reflectance.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 1 })
        }
    }

    @Test("The report keeps its context's illuminant")
    func reportKeepsTheIlluminant() {
        let report = UpsamplingComparison.run(context: SpectralContext(illuminantKelvin: PlanckianIlluminant.cieAKelvin))
        #expect(report.illuminantKelvin == PlanckianIlluminant.cieAKelvin)
    }

    @Test("upsample --out writes byte-identical files on every run")
    func upsampleWritesByteIdenticalFiles() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "emulsion-upsample-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let names = ["upsampling-comparison.json", "upsampling-comparison.md"]
        func run() throws -> [Data] {
            let outcome = try FitTool.perform(try FitCommand(arguments: ["upsample", "--out", dir.path]))
            #expect(outcome.succeeded)
            #expect(SpectralUpsamplingMethod.allCases.allSatisfy { outcome.text.contains($0.rawValue) })
            return try names.map { try Data(contentsOf: dir.appending(path: $0)) }
        }
        #expect(try run() == run())
    }
}
