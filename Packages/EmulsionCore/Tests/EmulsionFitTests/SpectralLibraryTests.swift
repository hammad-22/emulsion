import EmulsionCore
import Foundation
import Testing

@testable import EmulsionFit

@Suite("Clean-licence spectral library (MOV-208)")
struct SpectralLibraryTests {
    @Test("Planckian presets are 1 at 560 nm and positive across the grid")
    func planckianNormalizesAt560nm() {
        let temperatures = [
            PlanckianIlluminant.candleCCT, PlanckianIlluminant.warmTungstenCCT, PlanckianIlluminant.cieAKelvin,
            PlanckianIlluminant.studioTungstenCCT, PlanckianIlluminant.daylightCCT,
        ]
        for kelvin in temperatures {
            let spectrum = PlanckianIlluminant.spectrum(on: .standard, kelvin: kelvin)
            #expect(spectrum.count == SpectralGrid.standard.count)
            // 560 nm is index 36.
            #expect(abs(spectrum[36] - 1) < 1e-12, "kelvin=\(kelvin) gave \(spectrum[36])")
            #expect(spectrum.allSatisfy { $0.isFinite && $0 > 0 })
        }
    }

    @Test("CIE A preset reproduces CIE's defining formula: c2 = 1.435e7 nm·K at 2848 K (CIE 15:2004, ISO 11664-2)")
    func cieAMatchesItsDefiningFormula() {
        let cieSecondRadiationConstant = 1.435e7
        let cieKelvin = 2848.0
        for lambda in SpectralGrid.standard.wavelengths {
            let defined =
                pow(560 / lambda, 5) * expm1(cieSecondRadiationConstant / (cieKelvin * 560))
                / expm1(cieSecondRadiationConstant / (cieKelvin * lambda))
            let actual = PlanckianIlluminant.relativePower(nanometers: lambda, kelvin: PlanckianIlluminant.cieAKelvin)
            #expect(abs(actual - defined) / defined < 1e-12, "λ=\(lambda): \(actual) vs CIE \(defined)")
        }
    }

    @Test("CIE A white through the analytic observer lands within the observer's residual of the published xy")
    func cieAChromaticityNearPublishedValue() {
        // Published CIE 1931 2° chromaticity of illuminant A: (0.44758, 0.40745). With the SPD exact (test above),
        // the remaining gap is the Wyman–Sloan–Shirley observer fit and the 380–780 nm / 5 nm grid.
        let white = SpectralContext(grid: .standard, illuminantKelvin: PlanckianIlluminant.cieAKelvin).whitePoint
        let sum = white.x + white.y + white.z
        #expect(abs(white.x / sum - 0.44758) < 0.0015, "x=\(white.x / sum)")
        #expect(abs(white.y / sum - 0.40745) < 0.0015, "y=\(white.y / sum)")
    }

    @Test("Illuminant bins keep a narrow emission line's energy between grid points")
    func illuminantResamplingPreservesNarrowBandSpike() throws {
        // A sodium-like line peaking at 589 nm, between the 585 and 590 nm samples; area 1.
        let values = try SpectralLibrary.parseAndResample(
            text: "wavelength_nm,relative_power\n380,0\n588,0\n589,1\n590,0\n780,0\n", unit: .nanometers, kind: .illuminant,
            grid: .standard, file: "sodium.csv")
        let energy = values.reduce(0, +) * SpectralGrid.standard.stepNanometers
        #expect(abs(energy - 1) < 1e-12, "energy \(energy)")
        // 590 nm is index 42; its bin [587.5, 592.5] holds the whole line.
        #expect(abs(values[42] - 0.2) < 1e-12)
    }

    @Test("Illuminant bins at the grid edges average only the measured part (flat lamp stays flat)")
    func illuminantEdgeBinsAreNotHalved() throws {
        let values = try SpectralLibrary.parseAndResample(
            text: "380,1.0\n780,1.0\n", unit: .nanometers, kind: .illuminant, grid: .standard, file: "flat.csv")
        #expect(values.allSatisfy { abs($0 - 1) < 1e-12 }, "first \(values[0]), last \(values[values.count - 1])")
    }

    @Test("Loads a USGS v7-style spectrum (one value per row, wavelengths in µm in their own file) and an owner lamp")
    func loadsUSGSAndOwnerLamp() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let wavelengthSHA = try write(
            "splib07a Wavelengths synthetic\n0.350\n0.400\n0.550\n0.780\n0.850\n", "wavelengths.txt", in: directory)
        let spectrumSHA = try write("splib07a Record=1: synthetic\n0.10\n-1.23e34\n0.40\n0.80\n0.82\n", "spectrum.txt", in: directory)
        let lampSHA = try write("wavelength_nm,relative_power\n380,0.0\n450,1.0\n560,0.6\n780,0.02\n", "lamp.csv", in: directory)
        try writeManifest(
            [
                entry(
                    id: "usgs-synthetic", file: "spectrum.txt", sha: spectrumSHA, license: "public-domain",
                    extra: #""wavelengths": {"file": "wavelengths.txt", "sha256": "\#(wavelengthSHA)"}, "wavelengthUnit": "um""#),
                entry(id: "owner-lamp", file: "lamp.csv", sha: lampSHA, kind: "illuminant", license: "owner-measured"),
            ], in: directory)

        let library = try SpectralLibrary.load(from: directory)
        #expect(library.samples.map(\.entry.id) == ["usgs-synthetic", "owner-lamp"])

        let reflectance = library.samples[0]
        #expect(reflectance.values.count == SpectralGrid.standard.count)
        // 550 nm is index 34; the deleted 400 nm channel is interpolated across (0.35 → 0.55 µm).
        #expect(abs(reflectance.values[34] - 0.40) < 1e-12)
        #expect(abs(reflectance.values[4] - (0.10 + 0.30 * 50 / 200)) < 1e-12)

        let lamp = library.samples[1]
        #expect(lamp.values.allSatisfy { $0 >= 0 })
        #expect(lamp.values[14] > 0.95 && lamp.values[14] <= 1)
    }

    @Test("Refuses a value count that doesn't match the wavelength file")
    func refusesMismatchedWavelengthFile() throws {
        #expect(throws: FitError.self) {
            _ = try SpectralLibrary.parseAndResample(
                text: "header\n0.1\n0.2\n", wavelengthText: "header\n0.35\n0.55\n0.85\n", unit: .micrometers, kind: .reflectance,
                grid: .standard, file: "short.txt")
        }
    }

    @Test("Refuses NaN or infinite rows instead of interpolating across them")
    func refusesNonFiniteRows() {
        for row in ["450,NaN", "450,inf"] {
            #expect(throws: FitError.self) {
                _ = try SpectralLibrary.parseAndResample(
                    text: "nm,value\n380,0.0\n\(row)\n780,0.0\n", unit: .nanometers, kind: .illuminant, grid: .standard,
                    file: "bad.csv")
            }
        }
    }

    @Test(
        "Refuses copyleft, non-commercial and proprietary licences (MOV-94)",
        arguments: ["CC BY-SA 4.0", "CC BY-NC-ND 4.0", "All Rights Reserved", "proprietary", "GPL-3.0"])
    func refusesForbiddenLicenses(license: String) throws {
        try expectRefused(entry(id: "forbidden", file: "sample.csv", sha: flatSHA, license: license))
    }

    @Test("Refuses an entry marked copyrighted")
    func refusesCopyrightedEntry() throws {
        try expectRefused(entry(id: "copyrighted", file: "sample.csv", sha: flatSHA, copyrighted: "true"))
    }

    @Test("Refuses an entry that doesn't state whether it is copyrighted")
    func refusesEntryWithoutCopyrightStatement() throws {
        try expectRefused(
            #"{"id": "unstated", "file": "sample.csv", "kind": "reflectance", "source": "s", "license": "public-domain", "sha256": "\#(flatSHA)"}"#
        )
    }

    @Test("Refuses a wavelength file without its digest")
    func refusesUnpinnedWavelengthFile() throws {
        try expectRefused(entry(id: "unpinned", file: "sample.csv", sha: flatSHA, extra: #""wavelengths": {"file": "w.txt"}"#))
    }

    @Test("Refuses a SHA-256 mismatch")
    func refusesDigestMismatch() throws {
        try expectRefused(entry(id: "tampered", file: "sample.csv", sha: String(repeating: "0", count: 64)))
    }

    @Test("Clamps a lamp's dark-noise negatives to 0 but refuses real negative power")
    func clampsIlluminantNoiseNegatives() throws {
        let values = try SpectralLibrary.parseAndResample(
            text: "350,-0.0004\n380,-0.0004\n560,1.0\n780,0.0\n", unit: .nanometers, kind: .illuminant, grid: .standard,
            file: "noisy.csv")
        let zeroed = try SpectralLibrary.parseAndResample(
            text: "350,0\n380,0\n560,1.0\n780,0.0\n", unit: .nanometers, kind: .illuminant, grid: .standard, file: "zeroed.csv")
        #expect(values == zeroed)
        #expect(throws: FitError.self) {
            _ = try SpectralLibrary.parseAndResample(
                text: "380,-0.1\n560,1.0\n780,0.0\n", unit: .nanometers, kind: .illuminant, grid: .standard, file: "bad.csv")
        }
    }

    @Test("Checks the reflectance range only where the grid reads it (USGS infrared noise is ignored)")
    func ignoresOutOfRangeReflectanceOutsideTheGrid() throws {
        let values = try SpectralLibrary.parseAndResample(
            text: "0.35,0.2\n0.80,0.3\n2.20,1.003\n2.40,-0.01\n", unit: .micrometers, kind: .reflectance, grid: .standard,
            file: "usgs.txt")
        #expect(values.allSatisfy { $0 >= 0.2 && $0 <= 0.3 })
        #expect(throws: FitError.self) {
            _ = try SpectralLibrary.parseAndResample(
                text: "0.35,0.2\n0.79,1.2\n2.20,0.3\n", unit: .micrometers, kind: .reflectance, grid: .standard, file: "bad.txt")
        }
    }

    @Test("Refuses reflectance outside [0, 1]")
    func refusesOutOfRangeReflectance() {
        #expect(throws: FitError.self) {
            _ = try SpectralLibrary.parseAndResample(
                text: "380,0.5\n780,1.25\n", unit: .nanometers, kind: .reflectance, grid: .standard, file: "bad.csv")
        }
    }

    @Test(
        "Local spectral library loads when present",
        .enabled(if: SpectralLibraryTests.localLibraryAvailable))
    func localSpectralLibraryLoads() throws {
        #expect(try !SpectralLibrary.load(from: SpectralLibrary.defaultDirectory).samples.isEmpty)
    }

    static let localLibraryAvailable = SpectralLibrary.defaultDirectory.isExistingDirectory
    private static let flatText = "wavelength_nm,value\n380,0.5\n780,0.5\n"
    private let flatSHA = DigitizedChart.sha256(of: Data(flatText.utf8))

    private func entry(
        id: String, file: String, sha: String, kind: String = "reflectance", license: String = "public-domain",
        copyrighted: String = "false", extra: String? = nil
    ) -> String {
        let extraFields = extra.map { ", \($0)" } ?? ""
        return """
            {"id": "\(id)", "file": "\(file)", "sha256": "\(sha)", "kind": "\(kind)", "source": "synthetic", \
            "license": "\(license)", "copyrighted": \(copyrighted)\(extraFields)}
            """
    }

    private func expectRefused(_ entry: String) throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try write(Self.flatText, "sample.csv", in: directory)
        try writeManifest([entry], in: directory)
        #expect(throws: FitError.self) { _ = try SpectralLibrary.load(from: directory) }
    }

    private func writeManifest(_ entries: [String], in directory: URL) throws {
        let json = #"{"formatVersion": 1, "entries": [\#(entries.joined(separator: ", "))]}"#
        try write(json, SpectralLibraryManifest.fileName, in: directory)
    }

    private func makeTemporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appending(path: "emulsion-spectral-library-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    @discardableResult
    private func write(_ text: String, _ name: String, in directory: URL) throws -> String {
        let data = Data(text.utf8)
        try data.write(to: directory.appending(path: name), options: .atomic)
        return DigitizedChart.sha256(of: data)
    }
}
