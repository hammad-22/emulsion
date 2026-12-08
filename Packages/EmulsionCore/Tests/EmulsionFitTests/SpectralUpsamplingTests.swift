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
        let jh = JakobHanikaUpsampler(context: context)
        let pm = PetersMeseUpsampler(context: context)

        for gamut in [SpectralGamut.sRGB, .displayP3] {
            for color in UpsamplingComparison.standardTestColors {
                let result = method == .jakobHanika ? jh.upsample(rgb: color, gamut: gamut) : pm.upsample(rgb: color, gamut: gamut)
                #expect(result.reflectance.count == context.grid.count)
                #expect(result.reflectance.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 1 })
                #expect(result.roundTripRGBError < 1e-3, "\(method.rawValue) \(gamut.rawValue) \(color): err=\(result.roundTripRGBError)")
            }
        }
    }

    @Test("Both upsamplers handle Rec.2020 interior colors with bounded [0, 1] spectra", arguments: SpectralUpsamplingMethod.allCases)
    func rec2020InteriorColors(method: SpectralUpsamplingMethod) {
        let jh = JakobHanikaUpsampler(context: context)
        let pm = PetersMeseUpsampler(context: context)
        let interiorRec2020: [SIMD3<Double>] = [
            SIMD3(0.18, 0.18, 0.18),
            SIMD3(0.70, 0.15, 0.15),
            SIMD3(0.15, 0.70, 0.15),
            SIMD3(0.15, 0.15, 0.70),
            SIMD3(0.58, 0.36, 0.25),
        ]
        for color in interiorRec2020 {
            let result = method == .jakobHanika ? jh.upsample(rgb: color, gamut: .rec2020) : pm.upsample(rgb: color, gamut: .rec2020)
            #expect(result.reflectance.allSatisfy { $0 >= 0 && $0 <= 1 })
            #expect(result.roundTripRGBError < 1e-3, "\(method.rawValue) rec2020 \(color): err=\(result.roundTripRGBError)")
        }
    }

    @Test("HDR values (> 1.0) factor luminance cleanly while keeping reflectance in [0, 1]", arguments: SpectralUpsamplingMethod.allCases)
    func hdrLuminanceFactorization(method: SpectralUpsamplingMethod) {
        let jh = JakobHanikaUpsampler(context: context)
        let pm = PetersMeseUpsampler(context: context)
        let hdr = SIMD3(4.5, 2.1, 0.75)
        let result = method == .jakobHanika ? jh.upsample(rgb: hdr, gamut: .displayP3) : pm.upsample(rgb: hdr, gamut: .displayP3)
        #expect(abs(result.luminanceScale - 4.5) < 1e-12)
        #expect(result.reflectance.allSatisfy { $0 >= 0 && $0 <= 1 })
        let reconstructed = context.rgb(fromReflectance: result.reflectance, gamut: .displayP3) * result.luminanceScale
        let relativeError = simd_length(reconstructed - hdr) / result.luminanceScale
        #expect(relativeError < 1e-3)
    }

    @Test("Comparison report is deterministic and passes all checks")
    func comparisonReportDeterministic() throws {
        let first = UpsamplingComparison.run(context: context)
        let second = UpsamplingComparison.run(context: context)
        #expect(first == second)
        #expect(first.gamutSummaries.count == SpectralGamut.allCases.count * SpectralUpsamplingMethod.allCases.count)
        #expect(first.syntheticSummaries.count == SpectralUpsamplingMethod.allCases.count)
        for summary in first.gamutSummaries {
            #expect(summary.allBoundedUnitInterval)
        }
        for summary in first.syntheticSummaries {
            #expect(summary.maxRGBError < 1e-3)
            #expect(summary.meanSpectralRMSE < 0.15)
        }
        let outcome = try FitTool.perform(try FitCommand(arguments: ["upsample"]))
        #expect(outcome.succeeded)
        #expect(outcome.text.contains("jakob-hanika-2019"))
        #expect(outcome.text.contains("peters-mese-2019"))
    }

    @Test("Non-finite, black, and negative out-of-gamut RGB inputs remain finite and bounded", arguments: SpectralUpsamplingMethod.allCases)
    func edgeCaseInputsStayFiniteAndBounded(method: SpectralUpsamplingMethod) {
        let jh = JakobHanikaUpsampler(context: context)
        let pm = PetersMeseUpsampler(context: context)
        let edgeCases: [SIMD3<Double>] = [
            SIMD3(0, 0, 0),
            SIMD3(-0.1, 0.4, 0.2),
            SIMD3(.nan, 0.5, 0.5),
            SIMD3(.infinity, 0.5, 0.2),
        ]
        for color in edgeCases {
            let result = method == .jakobHanika ? jh.upsample(rgb: color, gamut: .displayP3) : pm.upsample(rgb: color, gamut: .displayP3)
            #expect(result.luminanceScale.isFinite && result.luminanceScale >= 1)
            #expect(result.reflectance.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 1 })
        }
    }

    @Test("Custom illuminant CCT propagates into UpsamplingComparisonReport and --out writes deterministic files")
    func customIlluminantAndFileOutput() throws {
        let tungsten = SpectralContext(illuminantKelvin: PlanckianIlluminant.tungstenCCT)
        let report = UpsamplingComparison.run(context: tungsten)
        #expect(report.illuminantKelvin == PlanckianIlluminant.tungstenCCT)

        let dir = FileManager.default.temporaryDirectory.appending(path: "emulsion-upsample-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let first = try FitTool.perform(try FitCommand(arguments: ["upsample", "--out", dir.path]))
        #expect(first.succeeded)
        let json1 = try Data(contentsOf: dir.appending(path: "upsampling-comparison.json"))
        let md1 = try Data(contentsOf: dir.appending(path: "upsampling-comparison.md"))
        _ = try FitTool.perform(try FitCommand(arguments: ["upsample", "--out", dir.path]))
        let json2 = try Data(contentsOf: dir.appending(path: "upsampling-comparison.json"))
        let md2 = try Data(contentsOf: dir.appending(path: "upsampling-comparison.md"))
        #expect(json1 == json2)
        #expect(md1 == md2)
    }
}
