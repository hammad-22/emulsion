import EmulsionFixtures
import Testing
import simd

@testable import EmulsionCore

/// RAW files keep colors outside Display P3 as negative channels. The film layers can't see negative light, and highlight
/// chroma retention must not either, or a saturated light changes hue as it brightens (MOV-244).
struct OutOfGamutHighlightTests {
    /// Linear P3 with the brightest channel at 1. The LEDs are synthetic spectra through a synthetic camera matrix, not
    /// measured lights.
    static let lights: [(name: String, light: SIMD3<Double>)] = [
        ("450 nm LED", [-0.030, -0.132, 1]), ("525 nm LED", [-0.137, 1, 0.1]), ("Rec.2020 blue", rec2020(0, 0, 1)),
        ("Rec.2020 green", rec2020(0, 1, 0)), ("Rec.2020 cyan", rec2020(0, 1, 1)),
    ]
    static let stops = Array(stride(from: -6.0, through: 6.0, by: 0.25))
    /// Nearly neutral prints have no steady hue to compare.
    static let hueChroma = 0.02

    static func rec2020(_ r: Double, _ g: Double, _ b: Double) -> SIMD3<Double> {
        let p3 = InputColorSpace.displayP3.toWorking.inverse * InputColorSpace.hlgRec2020.toWorking * SIMD3(r, g, b)
        return p3 / p3.max()
    }

    /// The largest change of OKLab hue, in degrees, from the print at 0 stops.
    static func hueDrift(_ prints: [SIMD3<Double>]) throws -> Double {
        let labs = prints.map(OutputGamut.oklab(fromLinearP3:))
        let middle = labs[try #require(stops.firstIndex(of: 0))]
        return labs.filter { hypot($0.y, $0.z) > hueChroma }.map { lab in
            abs(atan2(middle.y * lab.z - middle.z * lab.y, middle.y * lab.y + middle.z * lab.z)) * 180 / .pi
        }.max() ?? 0
    }

    static func ramp(_ light: SIMD3<Double>) -> [SIMD3<Double>] { stops.map { light * 0.18 * exp2($0) } }

    /// 26° and 16° with the photo's negative light in retention.
    @Test(arguments: ["450 nm LED", "Rec.2020 blue"], [0, 0.5, 1])
    func saturatedBlueKeepsItsHueAsItBrightens(_ name: String, _ color: Double) throws {
        let light = try #require(Self.lights.first { $0.name == name }).light
        let edit = RegressionCase.adjust(.neutral) { $0.color = color }
        let mirror = Self.ramp(light).map { OutputGamut.fitP3(edit.model.render($0, saturation: edit.printSaturation)) }
        let scene = Fixtures.row(Self.ramp(light).map { SIMD3<Float>($0) }, space: SceneFixtures.linearP3)
        let kernel = Fixtures.encodedFloats(try EmulsionTestCase.render(scene, edit), space: SceneFixtures.linearP3)
        let drifts = try (mirror: Self.hueDrift(mirror), kernel: Self.hueDrift(kernel))
        #expect(drifts.mirror < 8 && drifts.kernel < 8, "\(name) at Color \(color): \(drifts)")
    }

    /// Raising Color takes strong colors inside P3 below zero too; retention keeps reading those, so they look as before.
    @Test func lightInsideP3KeepsItsRaisedColor() {
        let model = FilmLook.stock
        let orange = SIMD3(1, 0.45, 0.02) * 0.18 * exp2(3)
        let light = FilmModel.saturated(orange, 2)
        #expect(light.min() < 0)
        #expect(model.exposeLayers(orange, saturation: 2, glow: .zero, layerReturn: .zero).light == light)
    }

    /// On both stocks, printed on film and on paper, as `FilmModelTests` (0.6 codes).
    @Test(arguments: FilmStockChoice.allCases, PrintMaterial.allCases)
    func kernelMatchesItsMirrorOnNegativeChannels(_ stock: FilmStockChoice, _ material: PrintMaterial) throws {
        let colors = Self.lights.flatMap { Self.ramp($0.light) }
        let scene = Fixtures.row(colors.map { SIMD3<Float>($0) }, space: SceneFixtures.linearP3)
        for color in [0, 1.0] {
            let edit = RegressionCase.adjust(.neutral) { ($0.stock, $0.printMaterial, $0.color) = (stock, material, color) }
            let gpu = EmulsionTestCase.codes(try EmulsionTestCase.render(scene, edit))
            for (light, code) in zip(colors, gpu) {
                let print = OutputGamut.fitP3(edit.model.render(light, lights: edit.printerLights, saturation: edit.printSaturation))
                let expected = SIMD3((0..<3).map { Fixtures.encode(print[$0]) * 255 })
                #expect(simd_abs(code - expected).max() < 0.6, "\(light) at Color \(color): \(code) vs \(expected)")
            }
        }
    }
}
