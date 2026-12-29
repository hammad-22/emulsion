import CoreImage
import EmulsionFixtures
import Foundation
import Testing
import simd

@testable import EmulsionCore
@testable import EmulsionLooks

/// The looks as LUTs from a camera signal to a display (MOV-46), read back and applied as a grading tool does.
@Suite struct LookPackageTests {
    static let renderer = EmulsionTestCase.sharedRenderer
    static let filmLooks = LookPackage().looks

    /// Scene light (linear sRGB): the 24-patch chart, skin across exposure and a gray wedge from −6 to +4 stops.
    static let light: [SIMD3<Double>] =
        Fixtures.linear(SceneFixtures.chart24()) + Fixtures.linear(SceneFixtures.skinLike())
        + (0...40).map { SIMD3(repeating: 0.18 * pow(2, -6 + Double($0) / 4)) }

    /// Colored light (linear sRGB) from mid-gray to +7 stops: lamps, neon and LEDs, where the gamut fit bends hardest.
    static let vividLight: [SIMD3<Double>] = {
        let levels = [0, 0.03, 0.08, 0.16, 0.4, 0.7, 1]
        let hues = levels.flatMap { r in levels.flatMap { g in levels.map { SIMD3(r, g, $0) } } }.filter { $0.max() == 1 }
        return (0...7).flatMap { stop in hues.map { $0 * 0.18 * pow(2, Double(stop)) } }
    }()

    /// `light` as `space`'s signal, by inverting the published decode.
    static func signal(_ light: SIMD3<Double>, in space: InputColorSpace) -> SIMD3<Double> {
        let source = space.toWorking.inverse * light
        return SIMD3((0..<3).map { space.formulaInput(ofLight: source[$0]) })
    }

    /// The engine's own print of signals, without the LUT, in Display P3.
    static func direct(_ signals: [SIMD3<Double>], _ look: Adjustments, from input: InputColorSpace) throws -> [SIMD3<Double>] {
        let image = Fixtures.row(signals.map { SIMD3<Float>($0) }, space: nil)
        let negative = try renderer.developer.scene(fromEncoded: image, as: input, range: input.formulaRange)
        return Fixtures.encodedFloats(try renderer.render(negative, look.pointwise), space: Renderer.outputSpace)
    }

    static func cube(_ look: Adjustments, from input: InputColorSpace, to output: LookLUTOutput, size: Int) throws -> ParsedCube {
        ParsedCube(Data(try renderer.lookLUT(look, title: "Test", from: input, to: output, size: size).text.utf8))
    }

    /// Linear light of a Rec.709 gamma 2.4 signal.
    static func rec709Light(_ signal: SIMD3<Double>) -> SIMD3<Double> {
        SIMD3((0..<3).map { ColorMath.decode(signal[$0], curve: .bt1886) })
    }
    static func displayP3(fromLinearSRGB light: SIMD3<Double>) -> SIMD3<Double> {
        let p3 = InputColorSpace.displayP3.toWorking.inverse * light
        return SIMD3((0..<3).map { Fixtures.encode(max(0, p3[$0])) })
    }

    /// The limits docs/ENGINE.md states ("Look packages").
    @Test(arguments: InputColorSpace.lookLUTInputs, LookPackage.sizes)
    func lutIsTheEnginesPrint(input: InputColorSpace, size: Int) throws {
        let lights = [(Self.light, size == 65 ? 1.2 : 2.5), (Self.vividLight, size == 65 ? 10 : 14)]
            .map { light, limit in (signals: light.map { Self.signal($0, in: input) }, limit: limit) }
        for look in Self.filmLooks {
            let lut = try Self.cube(look.adjustments, from: input, to: .displayP3, size: size)
            for (signals, limit) in lights {
                let direct = try Self.direct(signals, look.adjustments, from: input)
                let differences = zip(signals, direct).map { ColorDifference.deltaE2000(displayP3: lut.apply($0 * 1023), $1) }
                let summary = ColorDifference.Summary(differences)
                #expect(summary.max <= limit, "\(look.name): \(summary)")
            }
        }
    }

    /// Both outputs show the same light wherever Rec.709 holds it.
    @Test func rec709ShowsTheSameColorsAsDisplayP3() throws {
        let p3 = try Self.cube(.neutral, from: .arriLogC3, to: .displayP3, size: 33)
        let rec709 = try Self.cube(.neutral, from: .arriLogC3, to: .rec709, size: 33)
        let inside = zip(p3.values, rec709.values).filter { $0.1.min() > 0.02 && $0.1.max() < 0.99 }
        #expect(inside.count > 5000)
        let largest = inside.map { ColorDifference.deltaE2000(displayP3: $0.0, Self.displayP3(fromLinearSRGB: Self.rec709Light($0.1))) }
            .max()
        #expect(try #require(largest) < 0.1)
        #expect(rec709.values.allSatisfy { $0.min() >= 0 && $0.max() <= 1 })
    }

    /// The makers' 18% gray: S-Log3 420, LogC3 400, V-Log 433 of 1023, in the signal the LUT takes.
    @Test(arguments: [(InputColorSpace.sLog3SGamut3Cine, 420.0), (.arriLogC3, 400), (.vLog, 433)])
    func publishedGrayCodePrintsAsMidGray(input: InputColorSpace, code: Double) throws {
        #expect(abs(input.formulaInput(ofLight: 0.18) * 1023 - code) < 0.6)
        let gray = Fixtures.encodedFloats(
            try Self.renderer.render(
                Negative(image: Fixtures.row([SIMD3(repeating: 0.18)], space: Fixtures.linearSRGB), contract: .sceneReferred), .neutral),
            space: Renderer.outputSpace)[0]
        let lut = try Self.cube(.neutral, from: input, to: .displayP3, size: 65)
        #expect(ColorDifference.deltaE2000(displayP3: lut.apply(SIMD3(repeating: code)), gray) < 0.5)
    }

    @Test func spatialEffectsNeverChangeTheLUT() throws {
        let textured = RegressionCase.adjust {
            ($0.grain, $0.halation, $0.highlights, $0.shadows, $0.lightLeak) = (1, 1, 0.5, 0.5, 1)
        }
        #expect(
            try Self.cube(textured, from: .appleLog, to: .rec709, size: 33).values
                == Self.cube(.neutral, from: .appleLog, to: .rec709, size: 33).values)
    }

    /// The color mixer works on one pixel's color, so a look that uses it keeps it in the LUT.
    @Test func theColorMixerIsInTheLUT() throws {
        let mixed = RegressionCase.adjust {
            $0.colorMixer[.orange] = .init(hue: 0.3, saturation: -0.4, luminance: 0.2)
            $0.colorMixer[.blue] = .init(hue: -0.4, saturation: 0.3, luminance: -0.6)
        }
        let signals = Self.light.map { Self.signal($0, in: .arriLogC3) }
        let direct = try Self.direct(signals, mixed, from: .arriLogC3)
        let largest = { (look: Adjustments) in
            let lut = try Self.cube(look, from: .arriLogC3, to: .displayP3, size: 65)
            return zip(signals, direct).map { ColorDifference.deltaE2000(displayP3: lut.apply($0 * 1023), $1) }.max() ?? .infinity
        }
        let (withMixer, withoutMixer) = (try largest(mixed), try largest(.neutral))
        #expect(withMixer < 2.5, "\(withMixer)")
        #expect(withoutMixer > 5, "\(withoutMixer)")
    }

    @Test func digicamLooksAndDisplayInputsHaveNoLUT() {
        #expect(!Self.filmLooks.contains { $0.adjustments.process == .digicam })
        let digicam = RegressionCase.adjust { $0.process = .digicam }
        for (look, input) in [(digicam, InputColorSpace.appleLog), (.neutral, .rec709), (.neutral, .linearP3)] {
            #expect(throws: EmulsionError.noNegativeToExport) {
                try Self.renderer.lookLUT(look, title: "", from: input, to: .rec709, size: 33)
            }
        }
    }

    // MARK: The package

    @Test func packageHoldsOneLUTPerLookInputAndOutputWithItsREADME() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let package = LookPackage(looks: Array(Self.filmLooks.prefix(2)), inputs: [.arriLogC3, .appleLog], size: 33)
        let root = try package.write(to: directory, renderer: Self.renderer)
        let paths = try FileManager.default.subpathsOfDirectory(atPath: root.path(percentEncoded: false))
        #expect(Set(paths.filter { $0.hasSuffix(".cube") }) == Set(package.entries.map(\.path)))
        #expect(package.entries.count == 8)
        #expect(paths.contains("Rec.709 Gamma 2.4/ARRI LogC3 AWG3 (EI 800)/Everyday.cube"))
        let text = try String(contentsOf: root.appending(path: package.entries[0].path), encoding: .utf8)
        #expect(text.hasPrefix("TITLE \"Everyday - ARRI LogC3 / AWG3 (EI 800) to Rec.709 Gamma 2.4\"\n# Input: "))
        #expect(try String(contentsOf: root.appending(path: "README.txt"), encoding: .utf8) == package.readme)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path(percentEncoded: false)) == ["Emulsion Looks"])
        #expect(throws: (any Error).self, "an existing package is never overwritten") {
            try package.write(to: directory, renderer: Self.renderer)
        }
    }

    /// An interrupted or failed run must leave nothing that passes for a package or blocks the next run.
    @Test func failedPackageLeavesNothingBehind() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        // The first LUT writes; the second input has none.
        let failing = LookPackage(looks: Array(Self.filmLooks.prefix(1)), inputs: [.appleLog, .rec709], size: 33)
        #expect(throws: EmulsionError.noNegativeToExport) { try failing.write(to: directory, renderer: Self.renderer) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path(percentEncoded: false)).isEmpty)
    }

    @Test func everyFileNameIsUniqueAndPortable() {
        let entries = LookPackage().entries
        #expect(Set(entries.map { $0.path.lowercased() }).count == entries.count)
        for entry in entries {
            #expect(entry.path.split(separator: "/").count == 3)
            #expect(!entry.path.contains { "\\:*?\"<>|".contains($0) || !$0.isASCII })
        }
    }

    @Test func readmeStatesWhatIsLeftOutAndNamesNoFilmBrand() {
        let readme = LookPackage().readme
        for effect in ["grain", "halation", "light leaks", "Highlights and Shadows"] { #expect(readme.contains("- \(effect)")) }
        for look in Self.filmLooks { #expect(readme.contains("- \(look.name): ")) }
        for input in InputColorSpace.lookLUTInputs { #expect(readme.contains(input.title)) }
        for output in LookLUTOutput.allCases { #expect(readme.contains(output.title)) }
        #expect(readme.contains("DaVinci Intermediate and ACEScct are grading spaces"))
        let names = readme + LookPackage().entries.map(\.title).joined()
        for brand in ["kodak", "fuji", "portra", "cinestill", "ektar", "eterna", "ilford", "vision3"] {
            #expect(!names.localizedCaseInsensitiveContains(brand))
        }
    }
}
